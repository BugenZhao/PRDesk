import Foundation
import os

struct SyncResult: Sendable {
    var viewer: String
    var fetched: Int
    var finishedAt: Date
    var rateLimit: RateLimit?
}

enum SyncError: LocalizedError {
    case notFound(repo: String, number: Int)

    var errorDescription: String? {
        switch self {
        case let .notFound(repo, number): "#\(number) was not found in \(repo)."
        }
    }
}

/// Pulls tracked PRs and issues from GitHub into the local database.
///
/// The first sync looks back the device's `initialLookback`; later syncs only ask for items
/// updated since the previous sync started (minus some slack for search index lag).
/// Items on the triage board are tracked too; those no search finds are refreshed by id.
actor SyncEngine {
    static let owner = "vllm-project"
    static let name = "vllm"
    static let repo = "\(owner)/\(name)"
    private static let indexSlack: TimeInterval = 5 * 60
    /// Open board items are probed this often (see `probe(ids:)`), and fully refetched daily: the
    /// probe covers what changes without moving `updatedAt`, so the full refetch only catches what
    /// it might miss (an item it found unchanged that GitHub changed some other way).
    private static let boardRefreshInterval: TimeInterval = 5 * 60
    private static let boardFullRefreshInterval: TimeInterval = 24 * 3600
    /// The board is read every few minutes rather than every round; the app's own writes show
    /// at once anyway, so this only delays edits made on the web.
    private static let boardSyncInterval: TimeInterval = 3 * 60
    private static let lastSyncKey = "lastSyncStartedAt"
    private static let viewerKey = "viewer"
    /// When the board was last read and its items refreshed, kept so that a launch (on iOS, after
    /// every stop) waits out the same intervals instead of refetching every open board item.
    private static let boardSyncedKey = "boardSyncedAt"
    private static let boardRefreshedKey = "boardRefreshedAt"
    private static let boardFullyRefreshedKey = "boardFullyRefreshedAt"
    private static let windowLength: TimeInterval = 10 * 24 * 3600
    private static let maxConcurrentFetches = 6

    let client: GitHubClient
    let db: AppDatabase
    private let logger = Logger(subsystem: "com.bugenzhao.PRDesk", category: "Sync")
    private var isSyncing = false
    private var boardRefreshedAt: Date?
    private var boardFullyRefreshedAt: Date?
    private var boardSyncedAt: Date?
    private var boardTimesLoaded = false
    /// Ids needed to write to the board, from the latest board sync.
    var boardSchema: BoardQuery.Schema?
    /// When the app last wrote each board item, so a sync that read the board just before
    /// doesn't undo the write locally.
    var boardWrites: [Int: Date] = [:]
    /// Writes to board items that are shown locally and not through yet, by number: however long
    /// they take, a sync leaves the local entries.
    var pendingBoardWrites: [Int: Int] = [:]
    /// PRs put on the board as Good for the viewer's approval this session, so one taken off the
    /// board again isn't put back by a later look at the same approval.
    var approvalsAdded: Set<Int> = []
    /// PRs put on Desk for a reviewer's approval this session, for the same reason.
    var reviewerApprovalsMoved: Set<Int> = []

    init(client: GitHubClient, db: AppDatabase) {
        self.client = client
        self.db = db
    }

    /// Returns nil if a sync is already running. `includeBoard` reads the board even if it was read
    /// recently (for a sync the user asked for).
    func sync(includeBoard: Bool = false) async throws -> SyncResult? {
        guard !isSyncing else { return nil }
        isSyncing = true
        defer { isSyncing = false }

        let startedAt = Date()
        let viewer = try await viewer()
        if !boardTimesLoaded {
            boardSyncedAt = try await db.meta(Self.boardSyncedKey).flatMap(Self.parse)
            boardRefreshedAt = try await db.meta(Self.boardRefreshedKey).flatMap(Self.parse)
            boardFullyRefreshedAt = try await db.meta(Self.boardFullyRefreshedKey).flatMap(Self.parse)
            boardTimesLoaded = true
        }
        let since: Date = if let last = try await db.meta(Self.lastSyncKey).flatMap(Self.parse) {
            last.addingTimeInterval(-Self.indexSlack)
        } else {
            startedAt.addingTimeInterval(-DeviceRole.current.initialLookback)
        }

        // One advanced search for everything tracked; `involves:` covers author, assignee, mentions
        // and commenters, but not review requests or reviews. The parity agent's staging PRs on the
        // fork are a second, small search, and the viewer's own PRs there a third.
        let forkQuery = "repo:\(Fork.repo) \(Fork.qualifier(viewer: viewer))"
        let queries = [
            "repo:\(Self.repo) (involves:\(viewer) OR review-requested:\(viewer) OR reviewed-by:\(viewer) OR label:rust)",
            "repo:\(Parity.repo) \(Parity.qualifier)",
            forkQuery,
        ]
        // The fork's own search came after the others: its first run looks back as a first sync
        // would, once.
        let forkFilled = try await db.meta(Self.forkSearchKey) != nil
        let forkSince = forkFilled ? since : min(since, startedAt.addingTimeInterval(-DeviceRole.current.initialLookback))
        // Search pages are slow (GitHub computes mergeability and CI counts per PR), so long ranges
        // are cut into windows fetched in parallel; a short incremental range uses small pages.
        let jobs = queries.flatMap { query in
            let windows = Self.windows(from: query == forkQuery ? forkSince : since, to: startedAt)
            let pageSize = windows.count > 1 ? ItemQuery.fullSyncPageSize : ItemQuery.incrementalPageSize
            return windows.map { (query: query, from: $0.from, to: $0.to, pageSize: pageSize) }
        }
        // The board is read alongside the searches (its pages come one after another, so it takes
        // a while); its items are refreshed after them, once what the searches found is stored.
        let readBoard = includeBoard || boardSyncedAt.map { startedAt.timeIntervalSince($0) >= Self.boardSyncInterval } ?? true
        async let board = readBoard ? syncBoard() : nil
        var fetched = try await Self.concurrently(jobs) { job in
            try await self.fetch(query: job.query, from: job.from, to: job.to, pageSize: job.pageSize)
        }.reduce(0, +)
        if !forkFilled { try await db.setMeta(Self.forkSearchKey, Self.format(startedAt)) }
        if let contentIDs = try await board {
            fetched += try await refreshBoardItems(contentIDs)
            boardSyncedAt = startedAt
            try await db.setMeta(Self.boardSyncedKey, Self.format(startedAt))
            if DeviceRole.current.runsRules {
                await followApprovals(viewer: viewer, readAt: startedAt)
                await followReviewerApprovals(viewer: viewer, readAt: startedAt)
            }
        }

        await fetchCommits()
        await fillAdvisoryReviews()

        try await db.setMeta(Self.lastSyncKey, Self.format(startedAt))
        if try await db.meta(AppDatabase.baselineKey) == nil {
            try await db.setMeta(AppDatabase.baselineKey, Self.format(startedAt))
        }
        logger.info("Synced \(fetched) items updated since \(since, privacy: .public)")
        return await SyncResult(viewer: viewer, fetched: fetched, finishedAt: Date(), rateLimit: client.rateLimit)
    }

    /// Fetches the commits of PRs that may be stacked by commits, and of PRs the parity agent
    /// adopted, where their heads moved; a failure waits for the next round.
    private func fetchCommits() async {
        do {
            let ids = try await db.commitsDue()
            guard !ids.isEmpty else { return }
            let fetched = try await Self.concurrently(ids.chunked(ItemQuery.pageSize)) { chunk in
                try await self.client.query(ItemQuery.commits, variables: ItemQuery.NodesVariables(ids: chunk), as: ItemQuery.CommitsResponse.self)
                    .nodes.compactMap(\.self)
            }.flatMap(\.self)
            try await db.setCommits(fetched.map { node in
                let commits = node.commits.nodes?.compactMap { $0?.commit } ?? []
                var authors: [String] = []
                for login in commits.compactMap(\.author?.user?.login) where !authors.contains(login) {
                    authors.append(login)
                }
                return (node.id, commits.map(\.oid), authors, node.headRefOid)
            })
            logger.info("Fetched the commits of \(fetched.count) PRs")
        } catch {
            logger.error("Failed to fetch commits: \(String(describing: error), privacy: .public)")
        }
    }

    private static let advisoryReviewsKey = "advisoryReviewsFilled"
    /// Set once the viewer's own fork PRs were searched for as far back as a first sync looks.
    private static let forkSearchKey = "forkSearchFilled"

    /// Fetches, once, the reviews GitHub doesn't count (`Item.advisoryReviews`) of the open PRs
    /// stored before they were fetched with every item: a sync fetches only what was updated since
    /// the last, so those would wait for their next update. A failure tries again next sync.
    private func fillAdvisoryReviews() async {
        do {
            guard try await db.meta(Self.advisoryReviewsKey) == nil else { return }
            var open: [Item] = []
            for repo in [Self.repo, Parity.repo] {
                open += try await db.openPullRequests(repo: repo, updatedSince: .distantPast)
            }
            let fetched = try await Self.concurrently(open.map(\.id).chunked(ItemQuery.probePageSize)) { chunk in
                try await self.client.query(ItemQuery.opinions, variables: ItemQuery.NodesVariables(ids: chunk), as: ItemQuery.OpinionsResponse.self)
                    .nodes.compactMap(\.self)
            }.flatMap(\.self)
            let reviews = Dictionary(fetched.map { ($0.id, ItemQuery.advisoryReviews($0.opinions)) }, uniquingKeysWith: { a, _ in a })
            // Read again: a PR a search stored meanwhile has them already.
            let patched = try await db.items(ids: Array(reviews.keys)).compactMap { item -> Item? in
                guard let advisory = reviews[item.id], advisory != item.advisoryReviews else { return nil }
                var item = item
                item.advisoryReviews = advisory
                return item
            }
            try await db.upsert(patched)
            try await db.setMeta(Self.advisoryReviewsKey, Self.format(Date()))
            logger.info("Filled in the uncounted reviews of \(open.count) open PRs: \(patched.count) had some")
        } catch {
            logger.error("Failed to fill in uncounted reviews: \(String(describing: error), privacy: .public)")
        }
    }

    private static let approvalsKey = "approvalsFollowedAt"

    /// Does what `addApproved` does for approvals the viewer made elsewhere (on the web) since the
    /// previous look, minus the search's index slack. Runs right after a board read, so what is on
    /// the board is current; the first run only marks where to start, so older approvals stay as
    /// they are.
    func followApprovals(viewer: String, readAt: Date) async {
        do {
            if let previous = try await db.meta(Self.approvalsKey).flatMap(Self.parse) {
                let since = previous.addingTimeInterval(-Self.indexSlack)
                for item in try await db.openPullRequests(repo: Self.repo, updatedSince: since) where !item.isParity {
                    guard !approvalsAdded.contains(item.number), let review = item.review(by: viewer),
                          review.state == "APPROVED", let at = review.submittedAt, at > since
                    else { continue }
                    logger.info("Adding #\(item.number) to the board as Good: approved at \(at, privacy: .public)")
                    do {
                        try await addApproved(number: item.number, contentID: item.id)
                    } catch {
                        logger.error("Failed to add #\(item.number) as Good: \(String(describing: error), privacy: .public)")
                    }
                }
            }
            try await db.setMeta(Self.approvalsKey, Self.format(readAt))
        } catch {
            logger.error("Failed to follow approvals: \(String(describing: error), privacy: .public)")
        }
    }

    private static let reviewerApprovalsKey = "reviewerApprovalsFollowedAt"

    /// Puts on Desk the open PRs that someone the viewer hands PRs to (Request Review's people,
    /// `AppModel.reviewers`) approved since the previous look, minus the search's index slack, from
    /// Triage or Tray (`moveToDesk`). Their approvals are in the list's data, counted or not, so it
    /// costs no request but the write. Runs after a board read, as `followApprovals`; the first run
    /// only marks where to start.
    func followReviewerApprovals(viewer: String, readAt: Date) async {
        do {
            let reviewers: [String] = Defaults.get(.reviewers) ?? []
            if !reviewers.isEmpty, let previous = try await db.meta(Self.reviewerApprovalsKey).flatMap(Self.parse) {
                let since = previous.addingTimeInterval(-Self.indexSlack)
                for item in try await db.openPullRequests(repo: Self.repo, updatedSince: since) where !item.isParity {
                    guard !reviewerApprovalsMoved.contains(item.number),
                          let approval = (item.reviews + item.advisoryReviews).first(where: { review in
                              review.state == "APPROVED" && (review.submittedAt ?? .distantPast) > since
                                  && reviewers.contains { sameLogin($0, review.login) }
                          })
                    else { continue }
                    do {
                        if try await moveToDesk(item, viewer: viewer) {
                            reviewerApprovalsMoved.insert(item.number)
                            logger.info("Put #\(item.number) on Desk: approved by \(approval.login, privacy: .public)")
                        }
                    } catch {
                        logger.error("Failed to put #\(item.number) on Desk: \(String(describing: error), privacy: .public)")
                    }
                }
            }
            try await db.setMeta(Self.reviewerApprovalsKey, Self.format(readAt))
        } catch {
            logger.error("Failed to follow reviewers' approvals: \(String(describing: error), privacy: .public)")
        }
    }

    func viewer() async throws -> String {
        if let viewer = try await db.meta(Self.viewerKey) { return viewer }
        let response = try await client.query(ItemQuery.viewer, variables: [String: String](), as: ItemQuery.ViewerResponse.self)
        try await db.setMeta(Self.viewerKey, response.viewer.login)
        return response.viewer.login
    }

    /// Fetches one item by number, storing it unless `store` is false.
    func fetchItem(repo: String = SyncEngine.repo, number: Int, store: Bool = true) async throws -> Item {
        let (owner, name) = Self.split(repo)
        let response = try await client.query(
            ItemQuery.byNumber,
            variables: ItemQuery.NumberVariables(owner: owner, name: name, number: number),
            as: ItemQuery.NumberResponse.self
        )
        guard let item = response.repository?.issueOrPullRequest?.item(fetchedAt: Date()) else {
            throw SyncError.notFound(repo: repo, number: number)
        }
        if store { try await db.upsert([item]) }
        return item
    }

    /// One item by number with its description as plain text, for a link's preview. Not stored.
    func fetchPreview(repo: String, number: Int) async throws -> (item: Item, bodyText: String) {
        let (owner, name) = Self.split(repo)
        let response = try await client.query(
            ItemQuery.preview,
            variables: ItemQuery.NumberVariables(owner: owner, name: name, number: number),
            as: ItemQuery.PreviewResponse.self
        )
        guard let preview = response.repository?.issueOrPullRequest, let item = preview.node.item(fetchedAt: Date()) else {
            throw SyncError.notFound(repo: repo, number: number)
        }
        return (item, preview.bodyText ?? "")
    }

    /// The Markdown body of a pull request.
    func fetchBody(repo: String, number: Int) async throws -> String {
        struct Pull: Decodable, Sendable { let body: String? }
        return try await client.rest("GET", "/repos/\(repo)/pulls/\(number)", as: Pull.self).body ?? ""
    }

    /// Re-fetches the given items by node id, a few small batches at a time.
    func refresh(ids: [String]) async throws -> Int {
        try await Self.concurrently(ids.chunked(ItemQuery.pageSize)) { chunk in
            let response = try await self.client.query(ItemQuery.nodes, variables: ItemQuery.NodesVariables(ids: chunk), as: ItemQuery.NodesResponse.self)
            let now = Date()
            let items = response.nodes.compactMap { $0?.item(fetchedAt: now) }
            try await self.db.upsert(items)
            return items.count
        }.reduce(0, +)
    }

    /// Brings the given stored items up to date like `refresh(ids:)`, at a fraction of GitHub's
    /// time: items whose `updatedAt` moved are fetched again, and the rest only get their
    /// mergeability, CI and review decision, the parts that change without moving it.
    private func probe(ids: [String]) async throws -> Int {
        guard !ids.isEmpty else { return 0 }
        let probes = try await Self.concurrently(ids.chunked(ItemQuery.probePageSize)) { chunk in
            try await self.client.query(ItemQuery.probe, variables: ItemQuery.NodesVariables(ids: chunk), as: ItemQuery.ProbeResponse.self)
                .nodes.compactMap(\.self)
        }.flatMap(\.self)
        let stored = try await Dictionary(uniqueKeysWithValues: db.items(ids: ids).map { ($0.id, $0) })
        let now = Date()
        var moved: [String] = []
        var patched: [Item] = []
        for probe in probes {
            guard var item = stored[probe.id], item.updatedAt >= probe.updatedAt else {
                moved.append(probe.id)
                continue
            }
            guard item.mergeable != probe.mergeable || item.ci != probe.ci || item.reviewDecision != probe.reviewDecision
            else { continue }
            item.mergeable = probe.mergeable
            item.ci = probe.ci
            item.reviewDecision = probe.reviewDecision
            item.fetchedAt = now
            patched.append(item)
        }
        try await db.upsert(patched)
        logger.info("Probed \(ids.count) items: \(moved.count) moved, \(patched.count) patched")
        return try await refresh(ids: moved) + patched.count
    }

    /// Fetches board items missing locally at once, and brings the open ones up to date now and
    /// then, since the searches may not cover them. A failed refresh is retried next round rather
    /// than failing the sync, whose searches have landed by then.
    private func refreshBoardItems(_ contentIDs: [String]) async throws -> Int {
        let known = try await db.itemStates()
        let now = Date()
        var ids = contentIDs.filter { known[$0] == nil }
        var probed: [String] = []
        let refreshOpen = boardRefreshedAt.map { now.timeIntervalSince($0) >= Self.boardRefreshInterval } ?? true
        let fully = boardFullyRefreshedAt.map { now.timeIntervalSince($0) >= Self.boardFullRefreshInterval } ?? true
        if refreshOpen {
            let open = contentIDs.filter { known[$0] == .open }
            if fully { ids += open } else { probed = open }
        }
        do {
            let count = try await refresh(ids: ids) + probe(ids: probed)
            if refreshOpen {
                boardRefreshedAt = now
                try await db.setMeta(Self.boardRefreshedKey, Self.format(now))
                if fully {
                    boardFullyRefreshedAt = now
                    try await db.setMeta(Self.boardFullyRefreshedKey, Self.format(now))
                }
            }
            return count
        } catch {
            logger.error("Board item refresh failed: \(String(describing: error), privacy: .public)")
            return 0
        }
    }

    /// Runs `work` on each element, at most `maxConcurrentFetches` at a time.
    private static func concurrently<Element: Sendable, Result: Sendable>(
        _ elements: [Element],
        _ work: @escaping @Sendable (Element) async throws -> Result
    ) async throws -> [Result] {
        try await withThrowingTaskGroup(of: Result.self) { group in
            var pending = elements.makeIterator()
            var results: [Result] = []
            for _ in 0 ..< maxConcurrentFetches {
                guard let element = pending.next() else { break }
                group.addTask { try await work(element) }
            }
            while let result = try await group.next() {
                results.append(result)
                if let element = pending.next() {
                    group.addTask { try await work(element) }
                }
            }
            return results
        }
    }

    /// Fetches every item matching `query` updated in `[from, to]`, writing each page as it arrives.
    /// Search caps results at 1000, so larger windows are split in half.
    private func fetch(query: String, from: Date, to: Date?, pageSize: Int) async throws -> Int {
        let range = if let to { "\(Self.format(from))..\(Self.format(to))" } else { ">=\(Self.format(from))" }
        let q = "\(query) updated:\(range)"
        var after: String?
        var count = 0
        var pages = 0
        repeat {
            let page = try await client.query(
                ItemQuery.search,
                variables: ItemQuery.SearchVariables(q: q, first: pageSize, after: after),
                as: ItemQuery.SearchResponse.self
            ).search
            if after == nil, page.issueCount > ItemQuery.resultCap {
                let end = to ?? Date()
                if end.timeIntervalSince(from) > 3600 {
                    let mid = from.addingTimeInterval(end.timeIntervalSince(from) / 2)
                    logger.info("\(page.issueCount) results for \(q, privacy: .public); splitting")
                    return try await fetch(query: query, from: from, to: mid, pageSize: pageSize)
                        + fetch(query: query, from: mid, to: to, pageSize: pageSize)
                }
            }
            let now = Date()
            let items = page.nodes.compactMap { $0?.item(fetchedAt: now) }
            try await db.upsert(items)
            count += items.count
            // A search gives at most a thousand results: 50 pages of the smallest size.
            after = nextPageCursor(hasNextPage: page.pageInfo.hasNextPage, endCursor: page.pageInfo.endCursor, after: after, pages: &pages, limit: 60)
        } while after != nil
        return count
    }

    /// Splits `[from, to]` into consecutive windows; the last one is open-ended so nothing
    /// updated during the sync is missed.
    private static func windows(from: Date, to: Date) -> [(from: Date, to: Date?)] {
        var result: [(from: Date, to: Date?)] = []
        var start = from
        while to.timeIntervalSince(start) > windowLength {
            let end = start.addingTimeInterval(windowLength)
            result.append((start, end))
            start = end
        }
        result.append((start, nil))
        return result
    }

    /// `owner/name` as its two parts.
    static func split(_ repo: String) -> (owner: String, name: String) {
        let parts = repo.split(separator: "/", maxSplits: 1).map(String.init)
        return (parts.first ?? repo, parts.count > 1 ? parts[1] : "")
    }

    static func format(_ date: Date) -> String {
        // e.g. 2026-10-22T10:00:00Z, which search accepts in `updated:` ranges.
        date.formatted(.iso8601)
    }

    static func parse(_ string: String) -> Date? {
        try? Date(string, strategy: .iso8601)
    }
}
