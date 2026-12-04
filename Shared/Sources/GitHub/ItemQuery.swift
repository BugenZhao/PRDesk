import Foundation

/// GraphQL queries that fetch list-level item data, and the response shapes they decode into.
enum ItemQuery {
    /// Batch size for fetching items by id. GitHub spends about 0.3–0.5 s per open vllm PR on these
    /// fields, so 50 always ran past its 10 s limit (502/504) and even 25 came close.
    static let pageSize = 10
    /// Search page size for a full sync. Pages of 50 tracked PRs (with CI and reviews) often run
    /// past GitHub's time limit and fail with 502s; 25 don't, at about the same total cost.
    static let fullSyncPageSize = 25
    /// Search page size for incremental syncs, which usually find a handful of changes. GitHub
    /// charges for the nodes a page could return (50 per page costs 6 points, 20 costs 2).
    static let incrementalPageSize = 20
    /// Batch size for `probe`, which costs GitHub a fraction of the full fields per item.
    static let probePageSize = 25
    /// GitHub search never returns more than this many results for one query.
    static let resultCap = 1000

    private static let actor = "{ __typename login }"

    /// The head commit's CI rollup, as counts by state.
    private static let ci = """
    commits(last: 1) {
      nodes {
        commit {
          statusCheckRollup {
            state
            contexts(first: 1) {
              totalCount
              checkRunCountsByState { state count }
              statusContextCountsByState { state count }
            }
          }
        }
      }
    }
    """

    /// How many recent timeline events an item keeps (`Item.events`).
    static let eventLimit = 12

    /// Recent events used for Turn, unread state and the summary next to the title. A comment's
    /// `body` tells a command ("/ci run") from conversation: the source, as written, which costs GitHub
    /// no time we could measure (pages of 25 open PRs took 6–10 s either way), where `bodyText`, made
    /// from the rendered HTML, added about a second.
    private static let prEvents = """
    timelineItems(last: \(eventLimit), itemTypes: [ISSUE_COMMENT, PULL_REQUEST_REVIEW, PULL_REQUEST_COMMIT, HEAD_REF_FORCE_PUSHED_EVENT, MERGED_EVENT, CLOSED_EVENT, REOPENED_EVENT, READY_FOR_REVIEW_EVENT, REVIEW_REQUESTED_EVENT]) {
      nodes {
        __typename
        ... on IssueComment { author \(actor) createdAt body }
        ... on PullRequestReview { author \(actor) state submittedAt createdAt }
        ... on PullRequestCommit { commit { committedDate author { user { login } } } }
        ... on HeadRefForcePushedEvent { actor \(actor) createdAt }
        ... on MergedEvent { actor \(actor) createdAt }
        ... on ClosedEvent { actor \(actor) createdAt }
        ... on ReopenedEvent { actor \(actor) createdAt }
        ... on ReadyForReviewEvent { actor \(actor) createdAt }
        ... on ReviewRequestedEvent { actor \(actor) createdAt requestedReviewer { ... on User { login } } }
      }
    }
    """

    /// Who was @mentioned and when, kept apart so mentions of others don't crowd out the events.
    /// A MentionedEvent's actor is the person mentioned, not the one who wrote the mention.
    private static let mentions = """
    mentions: timelineItems(last: 5, itemTypes: [MENTIONED_EVENT]) {
      nodes { __typename ... on MentionedEvent { actor \(actor) createdAt } }
    }
    """

    private static let issueEvents = """
    timelineItems(last: 12, itemTypes: [ISSUE_COMMENT, CLOSED_EVENT, REOPENED_EVENT]) {
      nodes {
        __typename
        ... on IssueComment { author \(actor) createdAt body }
        ... on ClosedEvent { actor \(actor) createdAt }
        ... on ReopenedEvent { actor \(actor) createdAt }
      }
    }
    """

    static let fragments = """
    fragment PRFields on PullRequest {
      id number title url state isDraft createdAt updatedAt closedAt headRefName headRefOid baseRefName
      stack { number } stackEntry { position }
      firstCommit: commits(first: 1) { nodes { commit { oid } } }
      repository { nameWithOwner }
      author { login avatarUrl }
      additions deletions reviewDecision mergeable
      labels(first: 20) { nodes { name color } }
      reviewRequests(first: 30) {
        nodes { requestedReviewer { __typename ... on User { login } ... on Team { slug } } }
      }
      latestOpinionatedReviews(first: 30) { nodes { author { login } state submittedAt } }
      opinions: reviews(last: 30, states: [APPROVED, CHANGES_REQUESTED]) { nodes { author { login } state submittedAt authorCanPushToRepository } }
      \(ci)
      \(prEvents)
      \(mentions)
    }
    fragment IssueFields on Issue {
      id number title url state createdAt updatedAt closedAt
      repository { nameWithOwner }
      author { login avatarUrl }
      labels(first: 20) { nodes { name color } }
      assignees(first: 10) { nodes { login } }
      \(issueEvents)
      \(mentions)
    }
    """

    static let search = """
    query($q: String!, $first: Int!, $after: String) {
      search(query: $q, type: ISSUE_ADVANCED, first: $first, after: $after) {
        issueCount
        pageInfo { hasNextPage endCursor }
        nodes { __typename ...PRFields ...IssueFields }
      }
    }
    \(fragments)
    """

    static let nodes = """
    query($ids: [ID!]!) {
      nodes(ids: $ids) { __typename ...PRFields ...IssueFields }
    }
    \(fragments)
    """

    /// What can change about an item without moving its `updatedAt`: a PR's mergeability (its base
    /// branch moves), CI (checks finish) and review decision (branch rules or code owners change).
    /// Everything else is only worth fetching again once `updatedAt` moves. `reviewDecision` costs
    /// GitHub about 0.12 s per vllm PR, some 3 s a batch, well inside its time limit.
    static let probe = """
    query($ids: [ID!]!) {
      nodes(ids: $ids) {
        ... on PullRequest { id updatedAt mergeable reviewDecision \(ci) }
        ... on Issue { id updatedAt }
      }
    }
    """

    /// The commits of PRs that may be stacked by commits (`Stacks.commitParents`), or that the
    /// parity agent adopted (`Parity.Adoption.isPromoted`).
    static let commits = """
    query($ids: [ID!]!) {
      nodes(ids: $ids) {
        ... on PullRequest { id headRefOid commits(first: 100) { nodes { commit { oid author { user { login } } } } } }
      }
    }
    """

    /// The approvals and change requests of open PRs alone, to fill in `Item.advisoryReviews`
    /// once for the PRs stored before it was fetched (`SyncEngine.fillAdvisoryReviews`).
    static let opinions = """
    query($ids: [ID!]!) {
      nodes(ids: $ids) {
        ... on PullRequest { id opinions: reviews(last: 30, states: [APPROVED, CHANGES_REQUESTED]) { nodes { author { login } state submittedAt authorCanPushToRepository } } }
      }
    }
    """

    struct OpinionsResponse: Decodable, Sendable {
        struct Node: Decodable, Sendable {
            let id: String
            let opinions: Nodes<Review>
        }

        let nodes: [Node?]
    }

    /// The latest approval or change request of each reviewer who can't push, which GitHub
    /// doesn't count (`latestOpinionatedReviews` leaves them out).
    static func advisoryReviews(_ opinions: Nodes<Review>) -> [Item.Review] {
        var latest: [String: Item.Review] = [:]
        for review in opinions.values where review.authorCanPushToRepository == false {
            guard let login = review.author?.login else { continue }
            let key = login.lowercased()
            if let seen = latest[key], (seen.submittedAt ?? .distantPast) > (review.submittedAt ?? .distantPast) { continue }
            latest[key] = Item.Review(login: login, state: review.state, submittedAt: review.submittedAt)
        }
        return latest.values.sorted { ($0.submittedAt ?? .distantPast) < ($1.submittedAt ?? .distantPast) }
    }

    struct CommitsResponse: Decodable, Sendable {
        struct Node: Decodable, Sendable {
            let id: String
            let headRefOid: String
            let commits: CommitList
        }

        let nodes: [Node?]
    }

    static let byNumber = """
    query($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) {
        issueOrPullRequest(number: $number) { __typename ...PRFields ...IssueFields }
      }
    }
    \(fragments)
    """

    static let preview = """
    query($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) {
        issueOrPullRequest(number: $number) {
          __typename ...PRFields ...IssueFields
          ... on PullRequest { bodyText }
          ... on Issue { bodyText }
        }
      }
    }
    \(fragments)
    """

    static let viewer = "query { viewer { login } }"

    // MARK: Variables and responses

    struct SearchVariables: Encodable, Sendable {
        var q: String
        var first: Int
        var after: String?
    }

    struct NodesVariables: Encodable, Sendable {
        var ids: [String]
    }

    struct NumberVariables: Encodable, Sendable {
        var owner: String
        var name: String
        var number: Int
    }

    struct SearchResponse: Decodable, Sendable {
        let search: Connection
    }

    struct NodesResponse: Decodable, Sendable {
        let nodes: [Node?]
    }

    struct ProbeResponse: Decodable, Sendable {
        struct Node: Decodable, Sendable {
            let id: String
            let updatedAt: Date
            let mergeable: String?
            let reviewDecision: String?
            let commits: Nodes<Commit>?

            var ci: Item.CIStatus? { commits?.values.last?.commit.statusCheckRollup?.status }
        }

        let nodes: [Node?]
    }

    struct NumberResponse: Decodable, Sendable {
        struct Repository: Decodable, Sendable {
            let issueOrPullRequest: Node?
        }

        let repository: Repository?
    }

    struct PreviewResponse: Decodable, Sendable {
        struct Preview: Decodable, Sendable {
            let node: Node
            let bodyText: String?

            private enum CodingKeys: String, CodingKey { case bodyText }

            init(from decoder: any Decoder) throws {
                node = try Node(from: decoder)
                bodyText = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .bodyText)
            }
        }

        struct Repository: Decodable, Sendable {
            let issueOrPullRequest: Preview?
        }

        let repository: Repository?
    }

    struct ViewerResponse: Decodable, Sendable {
        struct Viewer: Decodable, Sendable { let login: String }
        let viewer: Viewer
    }

    struct Connection: Decodable, Sendable {
        struct PageInfo: Decodable, Sendable {
            let hasNextPage: Bool
            let endCursor: String?
        }

        let issueCount: Int
        let pageInfo: PageInfo
        let nodes: [Node?]
    }

    enum Node: Decodable, Sendable {
        case pullRequest(PullRequest)
        case issue(Issue)
        case other

        private enum TypeKey: String, CodingKey { case typename = "__typename" }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: TypeKey.self)
            switch try container.decode(String.self, forKey: .typename) {
            case "PullRequest": self = try .pullRequest(PullRequest(from: decoder))
            case "Issue": self = try .issue(Issue(from: decoder))
            default: self = .other
            }
        }

        func item(fetchedAt: Date) -> Item? {
            switch self {
            case let .pullRequest(pr): pr.item(fetchedAt: fetchedAt)
            case let .issue(issue): issue.item(fetchedAt: fetchedAt)
            case .other: nil
            }
        }
    }

    // MARK: Node shapes

    struct Nodes<T: Decodable & Sendable>: Decodable, Sendable {
        let nodes: [T?]?

        var values: [T] { nodes?.compactMap(\.self) ?? [] }
    }

    struct Actor: Decodable, Sendable {
        let login: String
        let avatarUrl: String?
    }

    /// An event actor; `__typename` tells bots apart.
    struct TypedActor: Decodable, Sendable {
        let typename: String?
        let login: String

        private enum CodingKeys: String, CodingKey {
            case typename = "__typename"
            case login
        }

        var isAutomated: Bool { typename == "Bot" || Item.Event.isAutomationLogin(login) }
    }

    struct Label: Decodable, Sendable {
        let name: String
        let color: String
    }

    struct Login: Decodable, Sendable {
        let login: String
    }

    struct Repository: Decodable, Sendable {
        let nameWithOwner: String
    }

    struct ReviewRequest: Decodable, Sendable {
        struct Reviewer: Decodable, Sendable {
            let login: String?
            let slug: String?
        }

        let requestedReviewer: Reviewer?
    }

    struct Review: Decodable, Sendable {
        let author: Login?
        let state: String
        let submittedAt: Date?
        /// Only asked for in `opinions`: `latestOpinionatedReviews` leaves out everyone who can't push.
        var authorCanPushToRepository: Bool? = nil
    }

    /// Some of a PR's commits.
    struct CommitList: Decodable, Sendable {
        struct Node: Decodable, Sendable {
            struct Inner: Decodable, Sendable {
                struct Author: Decodable, Sendable {
                    struct User: Decodable, Sendable { let login: String }
                    let user: User?
                }

                let oid: String
                /// Only in `ItemQuery.commits`.
                let author: Author?
            }

            let commit: Inner
        }

        let nodes: [Node?]?
    }

    struct Commit: Decodable, Sendable {
        struct Inner: Decodable, Sendable {
            let statusCheckRollup: Rollup?
        }

        let commit: Inner
    }

    struct Rollup: Decodable, Sendable {
        struct StateCount: Decodable, Sendable {
            let state: String
            let count: Int
        }

        struct Contexts: Decodable, Sendable {
            let totalCount: Int
            let checkRunCountsByState: [StateCount]?
            let statusContextCountsByState: [StateCount]?
        }

        let state: String
        let contexts: Contexts

        private static let failedCheckRuns: Set = ["FAILURE", "TIMED_OUT", "STARTUP_FAILURE", "ACTION_REQUIRED"]
        private static let pendingCheckRuns: Set = ["IN_PROGRESS", "PENDING", "QUEUED", "WAITING", "REQUESTED"]
        private static let failedStatuses: Set = ["FAILURE", "ERROR"]
        private static let pendingStatuses: Set = ["PENDING", "EXPECTED"]

        var status: Item.CIStatus {
            func sum(_ counts: [StateCount]?, _ states: Set<String>) -> Int {
                (counts ?? []).filter { states.contains($0.state) }.reduce(0) { $0 + $1.count }
            }
            return Item.CIStatus(
                state: state,
                total: contexts.totalCount,
                failed: sum(contexts.checkRunCountsByState, Self.failedCheckRuns)
                    + sum(contexts.statusContextCountsByState, Self.failedStatuses),
                pending: sum(contexts.checkRunCountsByState, Self.pendingCheckRuns)
                    + sum(contexts.statusContextCountsByState, Self.pendingStatuses)
            )
        }
    }

    /// One timeline node; which fields are present depends on `__typename`.
    struct TimelineNode: Decodable, Sendable {
        struct CommitInfo: Decodable, Sendable {
            struct Author: Decodable, Sendable { let user: Login? }
            let committedDate: Date
            let author: Author?
        }

        let typename: String
        let author: TypedActor?
        let actor: TypedActor?
        let createdAt: Date?
        let submittedAt: Date?
        let state: String?
        let commit: CommitInfo?
        /// Empty for team requests.
        let requestedReviewer: ReviewRequest.Reviewer?
        /// A comment's Markdown, read for commands and not kept.
        let body: String?

        private enum CodingKeys: String, CodingKey {
            case typename = "__typename"
            case author, actor, createdAt, submittedAt, state, commit, requestedReviewer, body
        }

        var event: Item.Event? {
            let who = author ?? actor
            func make(_ kind: Item.Event.Kind, at date: Date?, target: String? = nil) -> Item.Event? {
                date.map { Item.Event(kind: kind, actor: who?.login, isAutomated: who?.isAutomated ?? false, at: $0, target: target) }
            }
            switch typename {
            case "IssueComment":
                var event = make(.comment, at: createdAt)
                if let body, let command = ToolCommand(body: body) {
                    event?.kind = .command
                    event?.command = command
                }
                return event
            case "PullRequestReview":
                // A pending review is the viewer's unsubmitted draft.
                guard state != "PENDING" else { return nil }
                let kind: Item.Event.Kind = switch state {
                case "APPROVED": .approved
                case "CHANGES_REQUESTED": .changesRequested
                default: .reviewed
                }
                return make(kind, at: submittedAt ?? createdAt)
            case "PullRequestCommit":
                guard let commit else { return nil }
                let login = commit.author?.user?.login
                return Item.Event(kind: .commit, actor: login, isAutomated: login.map(Item.Event.isAutomationLogin) ?? false, at: commit.committedDate, target: nil)
            case "HeadRefForcePushedEvent": return make(.forcePush, at: createdAt)
            case "MergedEvent": return make(.merged, at: createdAt)
            case "ClosedEvent": return make(.closed, at: createdAt)
            case "ReopenedEvent": return make(.reopened, at: createdAt)
            case "ReadyForReviewEvent": return make(.readyForReview, at: createdAt)
            case "ReviewRequestedEvent": return make(.reviewRequested, at: createdAt, target: requestedReviewer?.login)
            case "MentionedEvent":
                // Nobody acted as far as activity goes; the actor is who was mentioned.
                return createdAt.map { Item.Event(kind: .mentioned, actor: nil, isAutomated: false, at: $0, target: actor?.login) }
            default: return nil
            }
        }
    }

    struct Stack: Decodable, Sendable { let number: Int }
    struct StackEntry: Decodable, Sendable { let position: Int }

    struct PullRequest: Decodable, Sendable {
        let id: String
        let number: Int
        let title: String
        let url: String
        let state: String
        let isDraft: Bool
        let createdAt: Date
        let updatedAt: Date
        let closedAt: Date?
        let headRefName: String
        let headRefOid: String
        let baseRefName: String
        let stack: Stack?
        let stackEntry: StackEntry?
        let firstCommit: CommitList?
        let repository: Repository
        let author: Actor?
        let additions: Int
        let deletions: Int
        let reviewDecision: String?
        let mergeable: String?
        let labels: Nodes<Label>
        let reviewRequests: Nodes<ReviewRequest>
        let latestOpinionatedReviews: Nodes<Review>
        let opinions: Nodes<Review>
        let commits: Nodes<Commit>
        let timelineItems: Nodes<TimelineNode>
        let mentions: Nodes<TimelineNode>

        private var advisoryReviews: [Item.Review] { ItemQuery.advisoryReviews(opinions) }

        func item(fetchedAt: Date) -> Item {
            Item(
                id: id,
                repo: repository.nameWithOwner,
                number: number,
                headRef: headRefName,
                baseRef: baseRefName,
                stackNumber: stack?.number,
                stackPosition: stackEntry?.position,
                firstCommit: firstCommit?.nodes?.first??.commit.oid,
                headCommit: headRefOid,
                kind: .pullRequest,
                title: title,
                url: url,
                state: Item.State(graphQL: state),
                isDraft: isDraft,
                author: author?.login,
                authorAvatarURL: author?.avatarUrl,
                createdAt: createdAt,
                updatedAt: updatedAt,
                closedAt: closedAt,
                additions: additions,
                deletions: deletions,
                reviewDecision: reviewDecision,
                mergeable: mergeable,
                ci: commits.values.last?.commit.statusCheckRollup?.status,
                labels: labels.values.map { Item.Label(name: $0.name, color: $0.color) },
                reviews: latestOpinionatedReviews.values.compactMap { review in
                    review.author.map { Item.Review(login: $0.login, state: review.state, submittedAt: review.submittedAt) }
                },
                advisoryReviews: advisoryReviews,
                reviewRequests: reviewRequests.values.compactMap { request in
                    guard let reviewer = request.requestedReviewer else { return nil }
                    return reviewer.login ?? reviewer.slug.map { "team:\($0)" }
                },
                assignees: [],
                events: events(timelineItems, mentions),
                fetchedAt: fetchedAt
            )
        }
    }

    struct Issue: Decodable, Sendable {
        let id: String
        let number: Int
        let title: String
        let url: String
        let state: String
        let createdAt: Date
        let updatedAt: Date
        let closedAt: Date?
        let repository: Repository
        let author: Actor?
        let labels: Nodes<Label>
        let assignees: Nodes<Login>
        let timelineItems: Nodes<TimelineNode>
        let mentions: Nodes<TimelineNode>

        func item(fetchedAt: Date) -> Item {
            Item(
                id: id,
                repo: repository.nameWithOwner,
                number: number,
                headRef: nil,
                kind: .issue,
                title: title,
                url: url,
                state: Item.State(graphQL: state),
                isDraft: false,
                author: author?.login,
                authorAvatarURL: author?.avatarUrl,
                createdAt: createdAt,
                updatedAt: updatedAt,
                closedAt: closedAt,
                additions: nil,
                deletions: nil,
                reviewDecision: nil,
                mergeable: nil,
                ci: nil,
                labels: labels.values.map { Item.Label(name: $0.name, color: $0.color) },
                reviews: [],
                reviewRequests: [],
                assignees: assignees.values.map(\.login),
                events: events(timelineItems, mentions),
                fetchedAt: fetchedAt
            )
        }
    }
}

/// Timeline events and mentions in time order.
private func events(_ timeline: ItemQuery.Nodes<ItemQuery.TimelineNode>, _ mentions: ItemQuery.Nodes<ItemQuery.TimelineNode>) -> [Item.Event] {
    (timeline.values + mentions.values).compactMap(\.event).sorted { $0.at < $1.at }
}

private extension Item.State {
    init(graphQL state: String) {
        switch state {
        case "MERGED": self = .merged
        case "CLOSED": self = .closed
        default: self = .open
        }
    }
}
