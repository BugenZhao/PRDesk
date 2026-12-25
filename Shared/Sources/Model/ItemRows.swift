import Foundation

/// An item with everything the list needs to show it.
struct ItemRow: Hashable, Sendable {
    var item: Item
    var state: ItemState
    var insight: ItemInsight
    /// The notification that brought the item to the Inbox.
    var note: InboxNote?
    /// The item's entry on the triage board, if it is on it.
    var board: BoardEntry?
    /// Its agent sessions, oldest first (`AppModel.sessionLinks`).
    var sessionLinks: [URL] = []
    /// In the Parity tab, the other end of the item's pipeline: the upstream PR promoted from a
    /// staging PR, or the staging PR of an upstream one.
    var paired: Item?
    /// Merger is merging `paired`, for its icon's color.
    var pairedIsMerging = false
    /// For an upstream PR the parity agent is adopting (or adopted), the adoption.
    var adoption: Parity.Adoption?
    /// For the viewer's own fork PR, what its row says about its upstream side (`Fork.Note`).
    var fork: Fork.Note?
    /// Its place on a stack's rail, when other members of its stack are in the same section.
    var rail: StackRail?
    /// Reviews by colleagues who can't push, which GitHub doesn't count.
    var colleagueReviews: [ColleagueReview] = []
    /// People the viewer hands PRs to (`AppModel.reviewers`) asked to review this open PR.
    var awaitedReviewers: [String] = []
    /// The PR's test lines, counted at its present head.
    var testLines: TestLines?
    /// For a selected row held where it was, the section it belongs in by now (a Status or pin
    /// set here or elsewhere), which it goes to once the selection moves on.
    var heading: Heading?

    struct Heading: Hashable, Sendable {
        var section: ListSection
        /// GitHub has the change: false while a board write of this app's is still on its way.
        var isSent: Bool

        /// "→ Good", the marker's text.
        var label: String { "→ \(section.headingTitle)" }
    }

    /// What the Size column shows: the production lines once the tests are counted, else all.
    var size: Size? {
        guard let additions = item.additions, let deletions = item.deletions else { return nil }
        guard let tests = testLines else { return Size(additions: additions, deletions: deletions, isCounted: false) }
        guard tests.additions + tests.deletions > 0 else { return Size(additions: additions, deletions: deletions) }
        return Size(
            additions: max(0, additions - tests.additions), deletions: max(0, deletions - tests.deletions),
            total: (additions, deletions)
        )
    }

    struct Size {
        var additions: Int
        var deletions: Int
        /// All the lines, when tests were taken off.
        var total: (additions: Int, deletions: Int)?
        /// The tests are counted (none, or taken off): the lines are production's. Otherwise they
        /// are all of them, shown in grays (`Color.rawAdded`, `rawRemoved`).
        var isCounted = true

        var lines: Int { additions + deletions }
        /// "+345 −13 with tests": the cell's tooltip.
        var help: String? {
            if !isCounted { return "Tests not counted" }
            return total.map { "+\($0.additions) −\($0.deletions) with tests" }
        }
    }

    var triage: TriageStatus? { board?.triage }
    /// Merger is merging the PR (Status Merging on the board).
    var isMerging: Bool { item.isOpen && triage == .merging }
    var priority: Priority? { board?.priorityValue }
    var area: Area? { board?.areaValue }
    /// Pinned on the board (its Pinned field).
    var isPinned: Bool { board?.isPinned == true }
    var comment: String? { board?.isArchived == false ? board?.comment : nil }

    /// What woke a Shelf item: someone asked the viewer directly after it was shelved, and the
    /// viewer hasn't answered.
    private var wake: DirectAsk? {
        guard triage == .skipped, let ask = insight.directAsk, ask.at > board?.statusAt ?? .distantPast else { return nil }
        return ask
    }

    /// Why a Shelf item is back in Triage.
    var wakeReason: String? { wake?.reason }

    /// The latest event is what woke the item (a comment that mentions the viewer and its
    /// mention are two events of one moment). A row that shows the latest event then shows it in
    /// the reason's color and leaves the reason's tag out, rather than say one thing twice.
    var wakeIsLatestEvent: Bool {
        guard let wake, let at = insight.summaryAt else { return false }
        return abs(at.timeIntervalSince(wake.at)) < 5
    }

    /// The Status as the list treats it: none for a woken Shelf item, which is back in Triage,
    /// and Desk for the viewer's own items without one, which have nothing to triage. The
    /// default is never written to the board.
    var listedTriage: TriageStatus? {
        if wakeReason != nil { return nil }
        return triage ?? (insight.isMine ? .working : nil)
    }
}

enum ListSection: String, CaseIterable, Codable, Sendable {
    case opened, recent, pinned, working, good, triage, backlog, fork, closed, skipped, muted, inbox
    case parityReview, parityDiscussing, parityApproved, parityUpstream, parityAdopted, parityParked, parityLanded, parityRejected

    /// The section's name as a held row's marker gives it (`ItemRow.Heading`).
    var headingTitle: String {
        self == .closed ? "Closed" : title
    }

    var title: String {
        switch self {
        case .opened: "Opened from links"
        case .recent: "Recently viewed"
        case .pinned: "Pinned"
        case .working: "Desk"
        case .good: "Good"
        case .triage: "Triage"
        case .backlog: "Tray"
        case .fork: "Fork"
        case .closed: "Recently closed"
        case .skipped: "Shelf"
        case .muted: "Attic"
        case .inbox: "Inbox"
        case .parityReview: "Review"
        case .parityDiscussing: "Discussing"
        case .parityApproved: "Approved"
        case .parityUpstream: "Upstream"
        case .parityAdopted: "Adopted"
        case .parityParked: "Parked"
        case .parityLanded: "Landed"
        case .parityRejected: "Rejected"
        }
    }

    /// What the section holds and how it relates to the board (Status on vllm-project #56).
    var help: String {
        switch self {
        case .opened:
            "Issues and PRs opened from links in the detail pane that aren't on the desk. Kept until you quit; add one (a) or give it a Status to keep it."
        case .recent:
            "The last \(Self.recentLimit) items you opened. Not tied to the board; they also stay in their own section."
        case .pinned:
            "Items you pinned (p), the board's Pinned field. Pinned items on the Desk (and Good) show only here; the others also stay in their own section."
        case .working:
            "Status Desk on the board (old Working, Good and Pending count too, and Merging, set on 🚀 and by Merger while it merges a PR), except approved PRs, and your own items without a Status. Pinned ones show in Pinned instead. Your own items go first. The subscription is left alone."
        case .good:
            "Status Desk (or Good) and approved: waiting to be merged. A PR you approve (here or on the web) goes on the board as Good if it isn't on it yet. Pinned ones show in Pinned instead. Your own items go first; PRs Merger is merging (Status Merging, a purple icon) go last."
        case .triage:
            "No Status yet: not on the board, on it without a Status, or Done but open again. Also Shelf items someone asked you about since, with the reason. Your own items count as Desk instead."
        case .backlog:
            "Status Tray (old Backlog): worth caring about, but later. Your own items go first. The subscription is left alone."
        case .fork:
            "Your own open PRs on your fork (\(Fork.repo)), not the parity agent's: work there for now, off the board, so no Status or pin. A tag says when the branch is open upstream too, or is left over: its upstream PR, or the PR it is based on, merged or closed. Drafts and left-over ones go last."
        case .closed:
            "Merged or closed in the last \(Int(Self.closedRetention / 86400)) days, whatever the Status. The board's own workflow sets Done."
        case .skipped:
            "Status Shelf (old Skipped): low priority, put aside for now. Unsubscribed, so GitHub only notifies on mentions or when you take part. Back in Triage when someone asks you directly; s shelves it again."
        case .muted:
            "Status Attic (old Muted): put away for good. Never back in Triage, and the Inbox and unread counts leave it out. Unsubscribed like Shelf: GitHub can't ignore an item, so mentions and review requests still notify, and the subscription they bring is turned off again."
        case .inbox:
            "GitHub notifications for this repository and your fork where you take part. Not tied to the board."
        case .parityReview:
            "Staging PRs of the parity agent waiting on your review: new, or the agent pushed or replied since you last commented. Approve to let it promote; Park makes it a draft (later), Close means no."
        case .parityDiscussing:
            "Staging PRs you commented on or asked changes of; the agent answers on its next daily run, or sooner if you say so in the PR's thread (t)."
        case .parityApproved:
            "Staging PRs you approved that have no upstream PR yet. Approving authorized the promote: the next daily run has it done, or say so in the PR's thread (t) to have it now. One whose Turn is yours, listed first, has the agent stopped with a question."
        case .parityUpstream:
            "Open upstream PRs promoted from staging PRs (bz/rust-parity-*), listed here rather than on the dashboard; review, CI and Turn are upstream's, Link is the staging PR. Approved ones wait for the agent's merge run."
        case .parityAdopted:
            "Other people's open upstream PRs the agent adopted and promoted: its fixes are on them as your commits, or, with nothing to push, they wait for your approval. They stay on the dashboard too; Link is the staging PR. Shelf or Attic takes one out of here."
        case .parityParked:
            "Staging PRs marked draft: parked as backlog by the agent until you resume them."
        case .parityLanded:
            "Upstream parity PRs, yours or adopted, merged in the last \(Int(Self.closedRetention / 86400)) days; Link is the staging PR they were promoted from."
        case .parityRejected:
            "Staging PRs closed without landing in the last \(Int(Self.closedRetention / 86400)) days: a no, which the agent records as an accepted divergence."
        }
    }

    static let defaultCollapsed: Set<ListSection> = [.backlog, .closed, .skipped, .muted, .parityParked, .parityLanded, .parityRejected]
    /// Closed or merged items stay visible this long after closing.
    static let closedRetention: TimeInterval = 14 * 24 * 3600
    static let recentLimit = 8

    /// The one triage section an item belongs to (besides Recently viewed and Pinned), or nil for
    /// items the app leaves alone or lists in the Parity tab.
    static func triageSection(of row: ItemRow) -> ListSection? {
        row.item.isParity ? nil : statusSection(of: row)
    }

    /// The section of the dashboard an item is listed in besides Recently viewed: Pinned stands in
    /// for Good and Desk, which sit right under it, so a pinned item there isn't listed twice.
    /// Pinned items elsewhere stay in their own section too (Triage still waits on a decision,
    /// and the collapsed ones say where an item goes back to).
    static func dashboardSection(of row: ItemRow) -> ListSection? {
        let section = triageSection(of: row)
        if row.isPinned, section == .working || section == .good { return .pinned }
        return section
    }

    /// The dashboard section an item's Status and state put it in, parity PRs included (which the
    /// dashboard leaves to the Parity tab), or nil for items the app leaves alone. The viewer's own
    /// fork PRs are off the board: Fork while open, then Recently closed.
    static func statusSection(of row: ItemRow) -> ListSection? {
        if row.item.isOnFork {
            guard row.insight.isMine else { return nil }
            return row.item.isOpen ? .fork : .closed
        }
        if row.board?.isForeign == true || !row.item.isUpstream { return nil }
        guard row.item.isOpen else { return .closed }
        switch row.listedTriage {
        case nil: return .triage
        // A PR Merger is merging stays where it was; it shows by its icon.
        case .working, .merging: return row.item.reviewDecision == "APPROVED" ? .good : .working
        case .backlog: return .backlog
        case .skipped: return .skipped
        case .muted: return .muted
        }
    }
}

/// A row of the table: a section header or an item within a section.
enum TableRow: Hashable {
    /// `inParity`: open parity PRs that would be in the section, listed in the Parity tab instead.
    case header(ListSection, count: Int, collapsed: Bool, inParity: Int = 0)
    case item(ListSection, ItemRow)

    var selectionID: TableSelection? {
        if case let .item(section, row) = self { TableSelection(section: section, itemID: row.item.id) } else { nil }
    }
}

/// The same item can appear in several sections, so a selection names both.
struct TableSelection: Hashable, Codable {
    var section: ListSection
    var itemID: Item.ID
}

/// Column-based ordering of rows within a section.
struct ItemSort: Equatable, Codable {
    enum Key: String, Codable {
        case priority, area, number, title, author, review, turn, ci, size, age, updated
    }

    var key: Key = .updated
    var ascending = false

    func areInIncreasingOrder(_ a: ItemRow, _ b: ItemRow) -> Bool {
        let result: ComparisonResult = switch key {
        case .priority: compare(a.priority?.rawValue ?? 9, b.priority?.rawValue ?? 9, reversed: true)
        case .area: compare(a.area?.rank ?? Area.allCases.count, b.area?.rank ?? Area.allCases.count, reversed: true)
        case .number: compare(a.item.number, b.item.number)
        case .title: a.item.title.localizedCaseInsensitiveCompare(b.item.title)
        case .author: (a.item.author ?? "").localizedCaseInsensitiveCompare(b.item.author ?? "")
        case .review: compare(a.insight.reviewMark, b.insight.reviewMark)
        case .turn: compare(a.insight.turn == .me ? 1 : 0, b.insight.turn == .me ? 1 : 0)
        case .ci: compare(a.item.ci?.failed ?? -1, b.item.ci?.failed ?? -1)
        case .size: compare(a.size?.lines ?? 0, b.size?.lines ?? 0)
        case .age: compare(a.item.createdAt, b.item.createdAt)
        case .updated: compare(a.item.updatedAt, b.item.updatedAt)
        }
        if result == .orderedSame {
            // An area has many items: within one, the order the list has on its own.
            if key == .area, a.item.updatedAt != b.item.updatedAt { return a.item.updatedAt > b.item.updatedAt }
            return a.item.number > b.item.number
        }
        return ascending ? result == .orderedAscending : result == .orderedDescending
    }

    /// For priority, "larger" means more important, so descending puts H first; for area, earlier
    /// on the board, so descending has the board's order and what has none last.
    private func compare<T: Comparable>(_ a: T, _ b: T, reversed: Bool = false) -> ComparisonResult {
        if a == b { return .orderedSame }
        return (a < b) != reversed ? .orderedAscending : .orderedDescending
    }
}
