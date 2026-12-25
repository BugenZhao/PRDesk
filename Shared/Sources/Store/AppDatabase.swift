import Foundation
import GRDB

/// The local SQLite cache.
final class AppDatabase: Sendable {
    let writer: DatabasePool

    var reader: any DatabaseReader { writer }

    init(path: String) throws {
        writer = try DatabasePool(path: path)
        try Self.migrator.migrate(writer)
    }

    /// Opens `~/Library/Application Support/PR Desk/db.sqlite`.
    static func openDefault() throws -> AppDatabase {
        try AppDatabase(path: directory.appending(path: "db.sqlite").path(percentEncoded: false))
    }

    static var directory: URL {
        let dir = URL.applicationSupportDirectory.appending(path: "PR Desk", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "item") { t in
                t.primaryKey("id", .text)
                t.column("number", .integer).notNull().unique()
                t.column("kind", .text).notNull()
                t.column("title", .text).notNull()
                t.column("url", .text).notNull()
                t.column("state", .text).notNull()
                t.column("isDraft", .boolean).notNull()
                t.column("author", .text)
                t.column("authorAvatarURL", .text)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull().indexed()
                t.column("closedAt", .datetime)
                t.column("additions", .integer)
                t.column("deletions", .integer)
                t.column("reviewDecision", .text)
                t.column("mergeable", .text)
                t.column("ci", .jsonText)
                t.column("labels", .jsonText).notNull()
                t.column("reviews", .jsonText).notNull()
                t.column("reviewRequests", .jsonText).notNull()
                t.column("assignees", .jsonText).notNull()
                t.column("fetchedAt", .datetime).notNull()
            }
            try db.create(table: "meta") { t in
                t.primaryKey("key", .text)
                t.column("value", .text).notNull()
            }
        }
        migrator.registerMigration("v2") { db in
            try db.alter(table: "item") { t in
                t.add(column: "events", .jsonText).notNull().defaults(to: "[]")
            }
            try db.create(table: "itemState") { t in
                t.primaryKey("number", .integer)
                t.column("priority", .integer)
                t.column("pinnedAt", .datetime)
                t.column("focusDismissedAt", .datetime)
                t.column("viewedAt", .datetime)
                t.column("seenAt", .datetime)
                t.column("untrackedAt", .datetime)
                t.column("manual", .boolean).notNull().defaults(to: false)
            }
            // Events were not fetched before; force the next sync to start over.
            try db.execute(sql: "DELETE FROM meta WHERE key = 'lastSyncStartedAt'")
        }
        migrator.registerMigration("v3") { db in
            try db.create(table: "userInfo") { t in
                t.primaryKey("login", .text)
                t.column("company", .text)
                t.column("orgs", .jsonText).notNull()
                t.column("emailDomains", .jsonText).notNull()
                t.column("fetchedAt", .datetime).notNull()
            }
            try db.create(table: "orgOverride") { t in
                t.column("login", .text).notNull()
                t.column("org", .text).notNull()
                t.column("include", .boolean).notNull()
                t.primaryKey(["login", "org"])
            }
        }
        migrator.registerMigration("v4") { db in
            try db.create(table: "detailCache") { t in
                t.primaryKey("number", .integer)
                t.column("json", .blob).notNull()
            }
        }
        migrator.registerMigration("v5") { db in
            // Comment bodies are now checked for "[AUTOMATED]"; refetch events and details.
            try db.execute(sql: "DELETE FROM meta WHERE key = 'lastSyncStartedAt'")
            try db.execute(sql: "DELETE FROM detailCache")
        }
        migrator.registerMigration("v6") { db in
            // Comments are no longer flagged by their text; refetch events and details flagged by v5.
            try db.execute(sql: "DELETE FROM meta WHERE key = 'lastSyncStartedAt'")
            try db.execute(sql: "DELETE FROM detailCache")
        }
        migrator.registerMigration("v7") { db in
            try db.create(table: "authorVote") { t in
                t.primaryKey("login", .text)
                t.column("vote", .integer).notNull()
                t.column("votedAt", .datetime).notNull()
            }
        }
        migrator.registerMigration("v8") { db in
            // Cached timelines predate hiding "[AUTOMATED]" comments with the bots.
            try db.execute(sql: "DELETE FROM detailCache")
        }
        migrator.registerMigration("v9") { db in
            // Triage moved to the board; local priority, dismissals and untracking are gone.
            try db.alter(table: "itemState") { t in
                t.drop(column: "priority")
                t.drop(column: "focusDismissedAt")
                t.drop(column: "untrackedAt")
                t.drop(column: "manual")
            }
            try db.create(table: "boardItem") { t in
                t.primaryKey("number", .integer)
                t.column("itemID", .text).notNull()
                t.column("contentID", .text).notNull()
                t.column("status", .text)
                t.column("statusAt", .datetime)
                t.column("priority", .text)
                t.column("comment", .text)
                t.column("isArchived", .boolean).notNull()
            }
            // New `label:rust` search and mention events; fetch everything again.
            try db.execute(sql: "DELETE FROM meta WHERE key = 'lastSyncStartedAt'")
        }
        migrator.registerMigration("v10") { db in
            try db.alter(table: "userInfo") { t in
                t.add(column: "mergedCount", .integer)
                t.add(column: "mergedFetchedAt", .datetime)
            }
        }
        migrator.registerMigration("v11") { db in
            // Stored events and timelines renamed `isBot` to `isAutomated`, and more comments now count
            // as automated; fetch items and details again.
            try db.execute(sql: "DELETE FROM item")
            try db.execute(sql: "DELETE FROM detailCache")
            try db.execute(sql: "DELETE FROM meta WHERE key = 'lastSyncStartedAt'")
        }
        migrator.registerMigration("v12") { db in
            // Prefetching compares each cached detail's item time without decoding the JSON; rows from
            // before have none and count as stale.
            try db.alter(table: "detailCache") { t in
                t.add(column: "itemUpdatedAt", .datetime)
            }
        }
        migrator.registerMigration("v13") { db in
            try db.alter(table: "itemState") { t in
                t.add(column: "subscriptionBeforeQuiet", .text)
            }
        }
        migrator.registerMigration("v14") { db in
            // Parity staging PRs live on a fork, so numbers are no longer unique: local state and
            // details are keyed by node id, and items carry their repository (and head branch).
            try db.create(table: "newItemState") { t in
                t.primaryKey("itemID", .text)
                t.column("pinnedAt", .datetime)
                t.column("viewedAt", .datetime)
                t.column("seenAt", .datetime)
                t.column("subscriptionBeforeQuiet", .text)
            }
            try db.execute(sql: """
                INSERT INTO newItemState (itemID, pinnedAt, viewedAt, seenAt, subscriptionBeforeQuiet)
                SELECT item.id, s.pinnedAt, s.viewedAt, s.seenAt, s.subscriptionBeforeQuiet
                FROM itemState s JOIN item ON item.number = s.number
                """)
            try db.drop(table: "itemState")
            try db.rename(table: "newItemState", to: "itemState")

            try db.create(table: "newDetailCache") { t in
                t.primaryKey("itemID", .text)
                t.column("json", .blob).notNull()
                t.column("itemUpdatedAt", .datetime)
            }
            try db.execute(sql: """
                INSERT INTO newDetailCache (itemID, json, itemUpdatedAt)
                SELECT item.id, d.json, d.itemUpdatedAt FROM detailCache d JOIN item ON item.number = d.number
                """)
            try db.drop(table: "detailCache")
            try db.rename(table: "newDetailCache", to: "detailCache")

            try db.create(table: "newItem") { t in
                t.primaryKey("id", .text)
                t.column("repo", .text).notNull()
                t.column("number", .integer).notNull()
                t.column("headRef", .text)
                t.column("kind", .text).notNull()
                t.column("title", .text).notNull()
                t.column("url", .text).notNull()
                t.column("state", .text).notNull()
                t.column("isDraft", .boolean).notNull()
                t.column("author", .text)
                t.column("authorAvatarURL", .text)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
                t.column("closedAt", .datetime)
                t.column("additions", .integer)
                t.column("deletions", .integer)
                t.column("reviewDecision", .text)
                t.column("mergeable", .text)
                t.column("ci", .jsonText)
                t.column("labels", .jsonText).notNull()
                t.column("reviews", .jsonText).notNull()
                t.column("reviewRequests", .jsonText).notNull()
                t.column("assignees", .jsonText).notNull()
                t.column("events", .jsonText).notNull().defaults(to: "[]")
                t.column("fetchedAt", .datetime).notNull()
                t.uniqueKey(["repo", "number"])
            }
            let columns = "id, number, kind, title, url, state, isDraft, author, authorAvatarURL, createdAt, updatedAt, closedAt, additions, deletions, reviewDecision, mergeable, ci, labels, reviews, reviewRequests, assignees, events, fetchedAt"
            try db.execute(sql: "INSERT INTO newItem (repo, \(columns)) SELECT 'vllm-project/vllm', \(columns) FROM item")
            try db.drop(table: "item")
            try db.rename(table: "newItem", to: "item")
            try db.create(index: "item_on_updatedAt", on: "item", columns: ["updatedAt"])
            // Head branches weren't fetched before, and the fork's PRs not at all; start over.
            try db.execute(sql: "DELETE FROM meta WHERE key = 'lastSyncStartedAt'")
        }
        migrator.registerMigration("v15") { db in
            try db.alter(table: "itemState") { t in
                t.add(column: "investigateSentAt", .datetime)
                t.add(column: "trackSentAt", .datetime)
                t.add(column: "mergeSentAt", .datetime)
            }
        }
        migrator.registerMigration("v16") { db in
            try db.alter(table: "boardItem") { t in
                t.add(column: "session", .text)
            }
        }
        migrator.registerMigration("v17") { db in
            try db.alter(table: "itemState") { t in
                t.add(column: "investigateNote", .text)
                t.add(column: "trackNote", .text)
                t.add(column: "mergeNote", .text)
            }
        }
        migrator.registerMigration("v18") { db in
            try db.alter(table: "itemState") { t in
                t.add(column: "yabTabID", .text)
            }
        }
        migrator.registerMigration("v19") { db in
            try db.alter(table: "item") { t in
                t.add(column: "baseRef", .text)
                t.add(column: "stackNumber", .integer)
                t.add(column: "stackPosition", .integer)
            }
            // Fetch every item again for its base branch and stack.
            try db.execute(sql: "DELETE FROM meta WHERE key = 'lastSyncStartedAt'")
        }
        migrator.registerMigration("v20") { db in
            try db.alter(table: "itemState") { t in
                t.add(column: "markedUnreadAt", .datetime)
            }
        }
        migrator.registerMigration("v21") { db in
            try db.alter(table: "item") { t in
                t.add(column: "firstCommit", .text)
                t.add(column: "commitCount", .integer) // no longer stored
            }
            // Fetch every item again for its first commit.
            try db.execute(sql: "DELETE FROM meta WHERE key = 'lastSyncStartedAt'")
        }
        migrator.registerMigration("v22") { db in
            try db.alter(table: "item") { t in
                t.add(column: "headCommit", .text)
                t.add(column: "commitOids", .text)
                t.add(column: "commitsHead", .text)
            }
            // Fetch every item again for its head commit.
            try db.execute(sql: "DELETE FROM meta WHERE key = 'lastSyncStartedAt'")
        }
        migrator.registerMigration("v23") { db in
            try db.alter(table: "userInfo") { t in
                t.add(column: "profileEmailDomain", .text)
            }
        }
        migrator.registerMigration("v24") { db in
            try db.alter(table: "userInfo") { t in
                t.add(column: "bio", .text)
            }
        }
        migrator.registerMigration("v25") { db in
            // Votes on people are gone.
            try db.drop(table: "authorVote")
        }
        migrator.registerMigration("v26") { db in
            // Pins are no longer mirrored into Yab.
            try db.alter(table: "itemState") { t in
                t.drop(column: "yabTabID")
            }
        }
        migrator.registerMigration("v27") { db in
            // Pins live on the board's Pinned field now; local ones carry over until it is read.
            try db.alter(table: "boardItem") { t in
                t.add(column: "pinned", .boolean).notNull().defaults(to: false)
            }
            try db.execute(sql: """
                UPDATE boardItem SET pinned = 1
                WHERE contentID IN (SELECT itemID FROM itemState WHERE pinnedAt IS NOT NULL)
                """)
            try db.alter(table: "itemState") { t in
                t.drop(column: "pinnedAt")
            }
        }
        migrator.registerMigration("v28") { db in
            try db.alter(table: "itemState") { t in
                t.add(column: "notificationReadAt", .datetime)
            }
        }
        migrator.registerMigration("v29") { db in
            try db.alter(table: "item") { t in
                t.add(column: "commitAuthors", .text)
            }
        }
        migrator.registerMigration("v30") { db in
            try db.alter(table: "itemState") { t in
                t.add(column: "quietCheckedAt", .datetime)
            }
        }
        migrator.registerMigration("v31") { db in
            try db.alter(table: "itemState") { t in
                t.add(column: "seenHeadOid", .text)
            }
        }
        migrator.registerMigration("v32") { db in
            try db.alter(table: "itemState") { t in
                t.add(column: "adoptSentAt", .datetime)
                t.add(column: "adoptNote", .text)
            }
        }
        migrator.registerMigration("v33") { db in
            // Were in each member's detail; they come in again with the details.
            try db.create(table: "stack") { t in
                t.column("repo", .text).notNull().collate(.nocase)
                t.column("number", .integer).notNull()
                t.column("entries", .text).notNull()
                t.column("fetchedAt", .datetime).notNull()
                t.primaryKey(["repo", "number"])
            }
        }
        migrator.registerMigration("v34") { db in
            try db.create(table: "inboxNote") { t in
                t.primaryKey("threadID", .text)
                t.column("repo", .text).notNull()
                t.column("number", .integer).notNull()
                t.column("reason", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
                t.column("isRead", .boolean).notNull()
                t.column("lastReadAt", .datetime)
            }
        }
        migrator.registerMigration("v35") { db in
            try db.alter(table: "boardItem") { t in
                t.add(column: "area", .text)
            }
        }
        migrator.registerMigration("v36") { db in
            // Filled as each item is next fetched.
            try db.alter(table: "item") { t in
                t.add(column: "advisoryReviews", .jsonText).notNull().defaults(to: "[]")
            }
        }
        migrator.registerMigration("v37") { db in
            try db.create(table: "testLines") { t in
                t.primaryKey("itemID", .text)
                t.column("head", .text).notNull()
                t.column("additions", .integer).notNull()
                t.column("deletions", .integer).notNull()
            }
        }
        migrator.registerMigration("v38") { db in
            // Filled as the board is next read.
            try db.create(table: "forkSession") { t in
                t.primaryKey("itemID", .text)
                t.column("session", .text).notNull()
            }
        }
        return migrator
    }
}

// MARK: - Stacks

extension PRStack: FetchableRecord, PersistableRecord {
    static let databaseTableName = "stack"
}

// MARK: - Test lines

extension TestLines: FetchableRecord, PersistableRecord {
    static let databaseTableName = "testLines"
}

extension AppDatabase {
    func saveTestLines(_ lines: TestLines) async throws {
        try await writer.write { db in try lines.save(db) }
    }

    /// The head each PR's test lines were counted at, by item id.
    func testLineHeads() async throws -> [Item.ID: String] {
        try await reader.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT itemID, head FROM testLines")
            return Dictionary(rows.map { ($0["itemID"], $0["head"]) }, uniquingKeysWith: { a, _ in a })
        }
    }
}

// MARK: - Inbox

extension InboxNote: FetchableRecord, PersistableRecord {
    static let databaseTableName = "inboxNote"
}

extension AppDatabase {
    /// The unread notifications as GitHub last gave them, newest first: what the Inbox starts with.
    func inboxNotes() async throws -> [InboxNote] {
        try await reader.read { db in try InboxNote.order(Column("updatedAt").desc).fetchAll(db) }
    }

    func setInboxNotes(_ notes: [InboxNote]) async throws {
        try await writer.write { db in
            try InboxNote.deleteAll(db)
            for note in notes { try note.save(db) }
        }
    }

    func removeInboxNote(threadID: String) async throws {
        _ = try await writer.write { db in try InboxNote.deleteOne(db, key: threadID) }
    }
}

// MARK: - Items

extension AppDatabase {
    func upsert(_ items: [Item]) async throws {
        guard !items.isEmpty else { return }
        try await writer.write { db in
            for item in items { try Self.store(item, in: db) }
        }
    }

    private static func store(_ item: Item, in db: Database) throws {
        // The commits a stack is worked out from are fetched apart; keep them.
        _ = try item.upsertAndFetch(db) { _ in
            [Column("commitOids").noOverwrite, Column("commitsHead").noOverwrite, Column("commitAuthors").noOverwrite]
        }
    }

    /// Stores an item fetched apart from the syncs (with its detail) if it is stored already and
    /// isn't older than what is: an item only opened from a link stays unstored, and a sync that
    /// landed meanwhile isn't undone. `stack` is the GitHub stack a PR was in by then, nil for none:
    /// stored either way, so whichever of its PRs is opened, the others show it as it is now.
    func refreshStored(_ item: Item, stack: PRStack?) async throws {
        try await writer.write { db in
            if let stored = try Date.fetchOne(db, sql: "SELECT updatedAt FROM item WHERE id = ?", arguments: [item.id]),
               stored <= item.updatedAt
            {
                try Self.store(item, in: db)
            }
            if item.kind == .pullRequest { try Self.store(stack, of: item, in: db) }
        }
    }

    /// Stores the stack `item` (just fetched) is in: the stack itself, kept in no other, and the
    /// place in it in its members' rows, which the list goes by.
    private static func store(_ stack: PRStack?, of item: Item, in db: Database) throws {
        let others = try PRStack.filter(Column("repo") == item.repo).fetchAll(db)
        // Two members' details can come in out of order.
        guard !others.contains(where: {
            ($0.number == stack?.number || $0.contains(item.number)) && $0.fetchedAt > item.fetchedAt
        }) else { return }
        let members = Set(stack?.entries.map(\.number) ?? []).union([item.number])
        for var other in others where other.number != stack?.number && other.entries.contains(where: { members.contains($0.number) }) {
            other.entries.removeAll { members.contains($0.number) }
            if other.entries.isEmpty { try other.delete(db) } else { try other.update(db) }
        }
        func place(_ number: Int, stack: Int?, position: Int?) throws {
            try db.execute(sql: """
                UPDATE item SET stackNumber = :stack, stackPosition = :position
                WHERE kind = 'pr' AND repo = :repo COLLATE NOCASE AND number = :number
                  AND (stackNumber IS NOT :stack OR stackPosition IS NOT :position)
                """, arguments: ["stack": stack, "position": position, "repo": item.repo, "number": number])
        }
        guard let stack else { return try place(item.number, stack: nil, position: nil) }
        try stack.save(db)
        for entry in stack.entries { try place(entry.number, stack: stack.number, position: entry.position) }
        // Those that left it; unless there are more members than were fetched.
        if stack.entries.count < PRStack.entryLimit {
            let left = try Int.fetchAll(
                db, sql: "SELECT number FROM item WHERE kind = 'pr' AND repo = ? COLLATE NOCASE AND stackNumber = ?",
                arguments: [item.repo, stack.number]
            )
            for number in left where !members.contains(number) { try place(number, stack: nil, position: nil) }
        }
    }

    /// PRs whose commits haven't been fetched at their current head, among those sharing their
    /// first commit (and repository and base branch) with another: the candidates for a stack from
    /// a fork; and open upstream PRs a parity staging PR adopts (`richard/adopt-<n>-…`), whose
    /// commits tell whether the adoption was promoted.
    func commitsDue() async throws -> [String] {
        try await reader.read { db in
            try String.fetchAll(db, sql: """
                SELECT id FROM item
                WHERE kind = 'pr' AND headCommit IS NOT NULL AND commitsHead IS NOT headCommit
                  AND ((repo, IFNULL(baseRef, ''), firstCommit) IN (
                    SELECT repo, IFNULL(baseRef, ''), firstCommit FROM item
                    WHERE kind = 'pr' AND firstCommit IS NOT NULL
                    GROUP BY repo, IFNULL(baseRef, ''), firstCommit HAVING COUNT(*) > 1)
                  OR state = 'open' AND repo = ? COLLATE NOCASE AND number IN (
                    SELECT CAST(substr(headRef, 15) AS INTEGER) FROM item
                    WHERE kind = 'pr' AND repo = ? COLLATE NOCASE AND headRef LIKE 'richard/adopt-%'))
                """, arguments: [SyncEngine.repo, Parity.repo])
        }
    }

    func setCommits(_ commits: [(id: String, oids: [String], authors: [String], head: String)]) async throws {
        guard !commits.isEmpty else { return }
        try await writer.write { db in
            for commit in commits {
                let oids = String(decoding: try JSONEncoder().encode(commit.oids), as: UTF8.self)
                let authors = String(decoding: try JSONEncoder().encode(commit.authors), as: UTF8.self)
                try db.execute(
                    sql: "UPDATE item SET commitOids = ?, commitAuthors = ?, commitsHead = ? WHERE id = ?",
                    arguments: [oids, authors, commit.head, commit.id]
                )
            }
        }
    }

    /// Changes a stored item's title, only while it is still `expected` (when given): a local
    /// rename shown ahead of GitHub, or taken back.
    func setTitle(_ title: String, id: String, expected: String? = nil) async throws {
        try await writer.write { db in
            if let expected {
                try db.execute(sql: "UPDATE item SET title = ? WHERE id = ? AND title = ?", arguments: [title, id, expected])
            } else {
                try db.execute(sql: "UPDATE item SET title = ? WHERE id = ?", arguments: [title, id])
            }
        }
    }

    func items(ids: [String]) async throws -> [Item] {
        try await reader.read { db in try Item.fetchAll(db, keys: ids) }
    }

    /// Open PRs of `repo` updated since `date`.
    func openPullRequests(repo: String, updatedSince date: Date) async throws -> [Item] {
        try await reader.read { db in
            try Item.filter(
                Column("repo").collating(.nocase) == repo && Column("kind") == Item.Kind.pullRequest.rawValue
                    && Column("state") == Item.State.open.rawValue && Column("updatedAt") >= date
            ).fetchAll(db)
        }
    }

    /// States of all cached items by node id.
    func itemStates() async throws -> [String: Item.State] {
        try await reader.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT id, state FROM item")
            return Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (String, Item.State)? in
                guard let state = Item.State(rawValue: row["state"]) else { return nil }
                return (row["id"], state)
            })
        }
    }
}

// MARK: - Detail cache

extension AppDatabase {
    // Whole-detail JSON coding is heavy; keep it off the caller's actor (usually main).
    @concurrent
    func cachedDetail(itemID: Item.ID) async throws -> ItemDetail? {
        let data = try await reader.read { db in
            try Data.fetchOne(db, sql: "SELECT json FROM detailCache WHERE itemID = ?", arguments: [itemID])
        }
        return data.flatMap { try? JSONDecoder().decode(ItemDetail.self, from: $0) }
    }

    @concurrent
    func saveDetail(_ detail: ItemDetail) async throws {
        let data = try JSONEncoder().encode(detail)
        try await writer.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO detailCache (itemID, json, itemUpdatedAt) VALUES (?, ?, ?)",
                arguments: [detail.id, data, detail.itemUpdatedAt]
            )
        }
    }

    /// When each cached detail's item was last updated, by item id.
    func cachedDetailTimes() async throws -> [Item.ID: Date] {
        try await reader.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT itemID, itemUpdatedAt FROM detailCache WHERE itemUpdatedAt IS NOT NULL")
            return Dictionary(rows.map { ($0["itemID"], $0["itemUpdatedAt"]) }, uniquingKeysWith: { a, _ in a })
        }
    }
}

// MARK: - Local state

extension AppDatabase {
    func state(_ itemID: Item.ID) async throws -> ItemState? {
        try await reader.read { db in try ItemState.fetchOne(db, key: itemID) }
    }

    /// Records when items' notifications were last read on GitHub.
    func setNotificationReadTimes(_ times: [Item.ID: Date]) async throws {
        try await writer.write { db in
            for (itemID, at) in times {
                var state = try ItemState.fetchOne(db, key: itemID) ?? ItemState(itemID: itemID)
                state.notificationReadAt = at
                try state.save(db)
            }
        }
    }

    /// Loads (or creates) the state for `itemID`, applies `change`, and saves it.
    func updateState(_ itemID: Item.ID, _ change: @escaping @Sendable (inout ItemState) -> Void) async throws {
        try await writer.write { db in
            var state = try ItemState.fetchOne(db, key: itemID) ?? ItemState(itemID: itemID)
            change(&state)
            try state.save(db)
        }
    }
}

// MARK: - Board

extension AppDatabase {
    /// Replaces the cached board with `entries`, except for `keeping`: numbers the app has just
    /// written, whose local value is newer than what the sync read; and the fork PRs' sessions with
    /// `forkSessions`, which the app never writes. Returns the entries it replaced.
    func replaceBoard(_ entries: [BoardEntry], keeping: Set<Int>, forkSessions: [ForkSession]) async throws -> [Int: BoardEntry] {
        try await writer.write { db in
            try ForkSession.deleteAll(db)
            for session in forkSessions { try session.save(db) }
            let previous = try Dictionary(uniqueKeysWithValues: BoardEntry.fetchAll(db).map { ($0.number, $0) })
            try BoardEntry.deleteAll(db)
            for var entry in entries where !keeping.contains(entry.number) {
                // Setting the same option again (renewing a skip) may leave GitHub's time alone.
                // The same status counts under either name (Shelf written as Skipped).
                if let old = previous[entry.number], old.triage.map({ $0 == entry.triage }) ?? (old.status == entry.status),
                   let at = old.statusAt, at > entry.statusAt ?? .distantPast {
                    entry.statusAt = at
                }
                try entry.insert(db)
            }
            for number in keeping {
                try previous[number]?.insert(db)
            }
            return previous
        }
    }

    func boardEntry(number: Int) async throws -> BoardEntry? {
        try await reader.read { db in try BoardEntry.fetchOne(db, key: number) }
    }

    /// Makes changes to the cached board, all at once; returns the entries as they were.
    func changeBoard(_ changes: [BoardChange]) async throws -> [Int: BoardEntry] {
        try await writer.write { db in
            var before: [Int: BoardEntry] = [:]
            for change in changes {
                let old = try BoardEntry.fetchOne(db, key: change.number)
                before[change.number] = old
                var entry = old ?? BoardEntry(number: change.number, itemID: "", contentID: change.contentID, isArchived: false)
                change.field.set(&entry)
                try entry.save(db)
            }
            return before
        }
    }

    /// Takes changes to the cached board back, where nothing else has been set since.
    func revertBoard(_ changes: [BoardChange], to before: [Int: BoardEntry]) async throws {
        try await writer.write { db in
            for change in changes {
                guard var entry = try BoardEntry.fetchOne(db, key: change.number) else { continue }
                let old = before[change.number]
                    ?? BoardEntry(number: change.number, itemID: "", contentID: change.contentID, isArchived: false)
                change.field.revert(&entry, to: old)
                entry.isArchived = old.isArchived
                if entry.itemID.isEmpty, entry.status == nil, entry.priority == nil, entry.area == nil, !entry.pinned {
                    try entry.delete(db)
                } else {
                    try entry.save(db)
                }
            }
        }
    }

    /// The board item an item has got by being put on the board.
    func setBoardItemID(_ itemID: String, number: Int) async throws {
        try await writer.write { db in
            guard var entry = try BoardEntry.fetchOne(db, key: number) else { return }
            entry.itemID = itemID
            try entry.save(db)
        }
    }

    func saveBoardEntry(_ entry: BoardEntry) async throws {
        try await writer.write { db in try entry.save(db) }
    }
}

// MARK: - Meta

extension AppDatabase {
    func meta(_ key: String) async throws -> String? {
        try await reader.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key])
        }
    }

    func setMeta(_ key: String, _ value: String) async throws {
        try await writer.write { db in
            try db.execute(
                sql: "INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                arguments: [key, value]
            )
        }
    }
}

// MARK: - Observation

/// Everything the list needs from the database, observed as one value.
struct Snapshot: Equatable, Sendable {
    var items: [Item] = []
    var states: [Item.ID: ItemState] = [:]
    /// Unread before this moment is ignored, so a first sync doesn't mark everything unread.
    var baseline: Date?
    /// The triage board, by item number.
    var board: [Int: BoardEntry] = [:]
    /// The Session fields of the parity fork's PRs on the board.
    var forkSessions: [Item.ID: String] = [:]
    /// The GitHub stacks seen in details.
    var stacks: [PRStack] = []
    /// PRs' test lines, as of the head each was counted at.
    var testLines: [Item.ID: TestLines] = [:]
}

extension AppDatabase {
    static let baselineKey = "unreadBaseline"

    func observeSnapshot() -> AsyncValueObservation<Snapshot> {
        ValueObservation
            .tracking { db in
                let baseline = try String
                    .fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [Self.baselineKey])
                    .flatMap { try? Date($0, strategy: .iso8601) }
                return try Snapshot(
                    items: Item.order(Item.Columns.updatedAt.desc).fetchAll(db),
                    states: Dictionary(uniqueKeysWithValues: ItemState.fetchAll(db).map { ($0.itemID, $0) }),
                    baseline: baseline,
                    board: Dictionary(uniqueKeysWithValues: BoardEntry.fetchAll(db).map { ($0.number, $0) }),
                    forkSessions: Dictionary(uniqueKeysWithValues: ForkSession.fetchAll(db).map { ($0.itemID, $0.session) }),
                    stacks: PRStack.fetchAll(db),
                    testLines: Dictionary(uniqueKeysWithValues: TestLines.fetchAll(db).map { ($0.itemID, $0) })
                )
            }
            .removeDuplicates()
            .values(in: reader)
    }
}
