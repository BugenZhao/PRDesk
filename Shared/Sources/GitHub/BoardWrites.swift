import Foundation
import os

/// One field of one item on the board, to be written.
struct BoardChange: Sendable {
    enum Field: Sendable, Equatable {
        case status(TriageStatus?)
        /// Status Good, for a PR the viewer approved.
        case good
        case priority(Priority?)
        case area(Area?)
        case pinned(Bool)

        var isStatus: Bool {
            switch self {
            case .status, .good: true
            case .priority, .area, .pinned: false
            }
        }

        func set(_ entry: inout BoardEntry) {
            entry.isArchived = false
            switch self {
            case let .status(status):
                entry.status = status?.rawValue
                entry.statusAt = Date()
            case .good:
                entry.status = "Good"
                entry.statusAt = Date()
            case let .priority(priority): entry.priority = priority?.optionName
            case let .area(area): entry.area = area?.rawValue
            case let .pinned(pinned): entry.pinned = pinned
            }
        }

        /// Puts the field back as `before` has it, unless it has been set to something else since.
        func revert(_ entry: inout BoardEntry, to before: BoardEntry) {
            var mine = entry
            set(&mine)
            switch self {
            case .status, .good:
                guard entry.status == mine.status else { return }
                entry.status = before.status
                entry.statusAt = before.statusAt
            case .priority:
                guard entry.priority == mine.priority else { return }
                entry.priority = before.priority
            case .area:
                guard entry.area == mine.area else { return }
                entry.area = before.area
            case .pinned:
                guard entry.pinned == mine.pinned else { return }
                entry.pinned = before.pinned
            }
        }

        /// The board's field and what goes in it; nil clears it.
        func value(in schema: BoardQuery.Schema) throws -> (fieldID: String, optionID: String?) {
            let (field, name, option): (BoardQuery.Schema.SelectField?, String, String?) = switch self {
            case let .status(status): (schema.status, "Status", status.map { status in
                    // Until the board's option is renamed, its previous name stands in.
                    schema.status?.options[status.rawValue] == nil ? status.previousName ?? status.rawValue : status.rawValue
                })
            case .good: (schema.status, "Status", "Good")
            case let .priority(priority): (schema.priority, "Priority", priority?.optionName)
            case let .area(area): (schema.area, "Area", area?.name)
            case let .pinned(pinned): (schema.pinned, "Pinned", pinned ? "Pinned" : nil)
            }
            guard let field else { throw BoardError.missingField(name) }
            guard let option else { return (field.id, nil) }
            // An area is written by its option's id, as it is read; the others by name.
            let id = if case let .area(area?) = self {
                field.options.values.first { $0 == area.rawValue }
            } else {
                field.options[option]
            }
            guard let id else { throw BoardError.missingOption(field: name, option: option) }
            return (field.id, id)
        }
    }

    var number: Int
    var contentID: String
    var field: Field
}

/// Changes made in the local board and not sent yet, with the entries as they were before.
struct AppliedBoardChanges: Sendable {
    var changes: [BoardChange]
    var before: [Int: BoardEntry]
}

/// What came of sending changes. Those not named here went through.
struct BoardOutcome: Sendable {
    /// Not written, and put back locally.
    var failed: [(number: Int, error: any Error)] = []
    /// Written, but the subscription that goes with the Status wasn't.
    var notFollowed: [(number: Int, error: any Error)] = []

    var isEmpty: Bool { failed.isEmpty && notFollowed.isEmpty }
}

/// Writes to the board, several items in one request: first all of them locally, so every row
/// shows its change at once (`apply`), then in batches to GitHub (`send`), each item succeeding or
/// failing on its own.
extension SyncEngine {
    /// Makes the changes in the local board. `send` (or `sendMerging`) must follow: until it is
    /// through, what the board says about these items is kept from undoing them.
    func apply(_ changes: [BoardChange]) async throws -> AppliedBoardChanges {
        hold(changes)
        do {
            for change in changes where change.field == .good { approvalsAdded.insert(change.number) }
            let before = try await db.changeBoard(changes)
            return AppliedBoardChanges(changes: changes, before: before)
        } catch {
            release(changes)
            throw error
        }
    }

    /// Sends changes made by `apply`: puts items not on the board (or archived) on it, sets their
    /// fields, and moves their subscriptions along with a new Status.
    func send(_ applied: AppliedBoardChanges) async -> BoardOutcome {
        var outcome = BoardOutcome()
        let schema: BoardQuery.Schema
        do {
            schema = try await self.schema()
        } catch {
            outcome.failed = applied.changes.map { ($0.number, error) }
            await finish(applied, outcome)
            return outcome
        }
        let placed = await place(applied, schema: schema, outcome: &outcome)
        await setFields(placed, schema: schema, outcome: &outcome)
        await followSubscriptions(applied, outcome: &outcome)
        await finish(applied, outcome)
        return outcome
    }

    /// Sends Status Merging for PRs just sent to Merger with 🚀 (SPEC §3.3). The board's automation
    /// sets an approved PR it has just been given to Good, which would overwrite Merging; so PRs
    /// not on the board yet (or archived) are put on it first, and Merging goes on once the
    /// automation has set their Status (or after a while without it), each when its own is there.
    /// The app shows Merging all along.
    func sendMerging(_ applied: AppliedBoardChanges) async -> BoardOutcome {
        var outcome = BoardOutcome()
        let isDry = isDryRun("set \(applied.changes.map { "#\($0.number)" }.joined(separator: ", ")) to Merging, once on the board")
        let schema: BoardQuery.Schema
        do {
            schema = try await self.schema()
        } catch {
            outcome.failed = applied.changes.map { ($0.number, error) }
            await finish(applied, outcome)
            return outcome
        }
        let isOn = { (change: BoardChange) in applied.before[change.number].map { !$0.itemID.isEmpty && !$0.isArchived } ?? false }
        var on = applied, off = applied
        on.changes = applied.changes.filter(isOn)
        off.changes = applied.changes.filter { !isOn($0) }
        let ready = await place(on, schema: schema, outcome: &outcome)
        await setFields(ready, schema: schema, outcome: &outcome)
        var waiting = await place(off, schema: schema, outcome: &outcome)
        let deadline = Date().addingTimeInterval(Self.automationWait)
        while !waiting.isEmpty {
            // At most ten looks at the same items: `RequestGuard` holds a dozen in a minute.
            if !isDry { try? await Task.sleep(for: .seconds(3)) }
            let left = isDry ? [] : await withoutStatus(waiting.map(\.itemID))
            let isOver = Date() >= deadline || Task.isCancelled
            if isOver, !left.isEmpty {
                Self.writesLogger.notice("No Status from the board's automation on \(left.count) items after \(Self.automationWait) s")
            }
            let set = waiting.filter { isOver || !left.contains($0.itemID) }
            waiting.removeAll { isOver || !left.contains($0.itemID) }
            await setFields(set, schema: schema, outcome: &outcome)
        }
        await followSubscriptions(applied, outcome: &outcome)
        await finish(applied, outcome)
        return outcome
    }

    /// Those of the board items that have no Status; all of them when GitHub doesn't say.
    private func withoutStatus(_ itemIDs: [String]) async -> Set<String> {
        struct Response: Decodable, Sendable {
            struct Node: Decodable, Sendable {
                struct Status: Decodable, Sendable { let name: String? }
                let id: String?
                let status: Status?
            }

            let nodes: [Node?]
        }
        let query = """
        query($ids: [ID!]!) {
          nodes(ids: $ids) {
            ... on ProjectV2Item {
              id
              status: fieldValueByName(name: "Status") { ... on ProjectV2ItemFieldSingleSelectValue { name } }
            }
          }
        }
        """
        var left = Set(itemIDs)
        if let response = try? await client.query(query, variables: ["ids": itemIDs], as: Response.self) {
            for case let node? in response.nodes where node.status?.name != nil {
                if let id = node.id { left.remove(id) }
            }
        }
        return left
    }

    private static let automationWait: TimeInterval = 30

    /// Puts a PR the viewer just approved on the board with Status Good, as the board's own "Code
    /// review approved" workflow does for items already on it (SPEC §3.1); those, and items of the
    /// other tracker, are left to it. Good counts as Desk, so the subscription stays.
    func addApproved(number: Int, contentID: String) async throws {
        if let entry = try await db.boardEntry(number: number), !entry.isArchived || entry.isForeign { return }
        let outcome = await send(try await apply([BoardChange(number: number, contentID: contentID, field: .good)]))
        if let error = outcome.failed.first?.error { throw error }
    }

    /// Sets a PR's Status to Desk for an approval by someone the viewer handed it to (SPEC §3.1),
    /// unless it already counts as Desk or the viewer put it on the Shelf or in the Attic, or it is
    /// the other tracker's. The subscription is the same for Triage, Tray and Desk.
    /// Returns whether it wrote.
    func moveToDesk(_ item: Item, viewer: String) async throws -> Bool {
        let entry = try await db.boardEntry(number: item.number)
        if entry?.isForeign == true { return false }
        switch entry?.triage {
        case .backlog: break
        // Untriaged; the viewer's own count as Desk already.
        case nil: if sameLogin(item.author, viewer) { return false }
        default: return false
        }
        let outcome = await send(try await apply([BoardChange(number: item.number, contentID: item.id, field: .status(.working))]))
        if let error = outcome.failed.first?.error { throw error }
        return true
    }

    // MARK: Steps

    /// A change whose item is on the board.
    private struct Placed {
        var change: BoardChange
        var itemID: String
    }

    /// The changes whose items are on the board, having put those on it that weren't (and taken
    /// archived ones out of the archive). A field to be cleared on an item not on it needs nothing.
    private func place(_ applied: AppliedBoardChanges, schema: BoardQuery.Schema, outcome: inout BoardOutcome) async -> [Placed] {
        var placed: [Int: Placed] = [:]
        var steps: [(change: BoardChange, mutation: GitHubClient.Mutation)] = []
        for change in applied.changes {
            // A write of another field may have put it on the board since.
            let now = try? await db.boardEntry(number: change.number)
            let itemID = now?.itemID ?? applied.before[change.number]?.itemID ?? ""
            let isCleared: Bool
            do {
                isCleared = try change.field.value(in: schema).optionID == nil
            } catch {
                outcome.failed.append((change.number, error))
                continue
            }
            if itemID.isEmpty {
                // Dry: nothing is sent for it, and nothing needs its id.
                if isDryRun("add #\(change.number) to the board") {
                    placed[change.number] = Placed(change: change, itemID: "")
                } else if !isCleared {
                    steps.append((change, GitHubClient.Mutation(
                        field: "addProjectV2ItemById", inputType: "AddProjectV2ItemByIdInput",
                        input: ["projectId": .string(schema.projectID), "contentId": .string(change.contentID)], selection: "item { id }"
                    )))
                }
            } else {
                placed[change.number] = Placed(change: change, itemID: itemID)
                if applied.before[change.number]?.isArchived == true, !isDryRun("unarchive #\(change.number)") {
                    steps.append((change, GitHubClient.Mutation(
                        field: "unarchiveProjectV2Item", inputType: "UnarchiveProjectV2ItemInput",
                        input: ["projectId": .string(schema.projectID), "itemId": .string(itemID)]
                    )))
                }
            }
        }
        for (step, result) in zip(steps, await client.mutate(steps.map(\.mutation))) {
            let number = step.change.number
            switch result {
            case let .success(payload):
                guard placed[number] == nil else { continue }
                guard let itemID = payload.item?.id else {
                    outcome.failed.append((number, BoardError.notAdded))
                    continue
                }
                placed[number] = Placed(change: step.change, itemID: itemID)
                try? await db.setBoardItemID(itemID, number: number)
            case let .failure(error):
                placed[number] = nil
                outcome.failed.append((number, error))
            }
        }
        return applied.changes.compactMap { placed[$0.number] }
    }

    private func setFields(_ placed: [Placed], schema: BoardQuery.Schema, outcome: inout BoardOutcome) async {
        var sent: [(number: Int, mutation: GitHubClient.Mutation)] = []
        for item in placed {
            let number = item.change.number
            do {
                let (fieldID, optionID) = try item.change.field.value(in: schema)
                if isDryRun("set board field \(fieldID) of #\(number) to \(optionID ?? "nothing")") { continue }
                var input: [String: GitHubClient.Mutation.Value] = [
                    "projectId": .string(schema.projectID), "itemId": .string(item.itemID), "fieldId": .string(fieldID),
                ]
                if let optionID {
                    input["value"] = .object(["singleSelectOptionId": optionID])
                    sent.append((number, GitHubClient.Mutation(
                        field: "updateProjectV2ItemFieldValue", inputType: "UpdateProjectV2ItemFieldValueInput", input: input
                    )))
                } else {
                    sent.append((number, GitHubClient.Mutation(
                        field: "clearProjectV2ItemFieldValue", inputType: "ClearProjectV2ItemFieldValueInput", input: input
                    )))
                }
            } catch {
                outcome.failed.append((number, error))
            }
        }
        for (item, result) in zip(sent, await client.mutate(sent.map(\.mutation))) {
            if case let .failure(error) = result { outcome.failed.append((item.number, error)) }
        }
    }

    /// Puts back locally what wasn't written, and lets a board being read have its say again. A
    /// request whose answer didn't come may have been carried out, so GitHub is asked how those
    /// items stand, where it answers.
    private func finish(_ applied: AppliedBoardChanges, _ outcome: BoardOutcome) async {
        let numbers = Set(outcome.failed.map(\.number))
        let failed = applied.changes.filter { numbers.contains($0.number) }
        if !failed.isEmpty {
            do {
                try await db.revertBoard(failed, to: applied.before)
            } catch {
                Self.writesLogger.error("Failed to put board entries back: \(error)")
            }
            for change in failed { approvalsAdded.remove(change.number) }
        }
        release(failed, isWritten: false)
        release(applied.changes.filter { !numbers.contains($0.number) })
        if !failed.isEmpty { try? await refreshBoardEntries(contentIDs: failed.map(\.contentID)) }
    }

    // MARK: Subscriptions

    /// Moves subscriptions along with Status changes (`followSubscriptions(from:)`). A companion
    /// leaves them to the primary device, which follows the change on the board.
    private func followSubscriptions(_ applied: AppliedBoardChanges, outcome: inout BoardOutcome) async {
        guard DeviceRole.current.runsRules else { return }
        let failed = Set(outcome.failed.map(\.number))
        let moves = applied.changes.compactMap { change -> StatusMove? in
            guard !failed.contains(change.number), case let .status(status) = change.field else { return nil }
            return StatusMove(number: change.number, contentID: change.contentID, from: applied.before[change.number]?.triage, to: status)
        }
        outcome.notFollowed += await followSubscriptions(moves).map { move, error in
            (move.number, BoardError.subscription(status: move.to?.rawValue ?? "untriaged", underlying: error.localizedDescription))
        }
    }

    struct StatusMove: Sendable {
        var number: Int
        var contentID: String
        var from: TriageStatus?
        var to: TriageStatus?
    }

    /// Moves subscriptions along with Status changes: going quiet records the viewer's
    /// subscription and unsubscribes; leaving puts the recorded one back (SUBSCRIBED if none was
    /// recorded), so undoing a skip restores exactly what was there. Setting the same status again
    /// (renewing a woken skip) unsubscribes again, since a mention may have subscribed the viewer.
    /// Returns those that failed.
    func followSubscriptions(_ moves: [StatusMove]) async -> [(move: StatusMove, error: any Error)] {
        var failed: [(move: StatusMove, error: any Error)] = []
        let goingQuiet = moves.filter { $0.to?.subscription != nil && $0.from?.isQuiet != true }
        var unread: [String: any Error] = [:]
        for chunk in goingQuiet.chunked(50) {
            do {
                let current = try await viewerSubscriptions(subjectIDs: chunk.map(\.contentID))
                for move in chunk {
                    let subscription = current[move.contentID]
                    try await db.updateState(move.contentID) { $0.subscriptionBeforeQuiet = subscription }
                }
            } catch {
                for move in chunk { unread[move.contentID] = error }
            }
        }
        var sets: [(move: StatusMove, state: String)] = []
        for move in moves {
            if let error = unread[move.contentID] {
                failed.append((move, error))
            } else if let quiet = move.to?.subscription {
                if move.to == move.from || quiet != move.from?.subscription { sets.append((move, quiet)) }
            } else if move.from?.isQuiet == true {
                // GitHub no longer takes IGNORED on an issue or PR; unsubscribing comes closest.
                let recorded = try? await db.state(move.contentID)?.subscriptionBeforeQuiet
                sets.append((move, recorded.map { $0 == "IGNORED" ? "UNSUBSCRIBED" : $0 } ?? "SUBSCRIBED"))
            }
        }
        for (set, result) in zip(sets, await setSubscriptions(sets.map { ($0.move.contentID, $0.state) })) {
            switch result {
            case .success:
                if set.move.to?.subscription == nil {
                    try? await db.updateState(set.move.contentID) { $0.subscriptionBeforeQuiet = nil }
                }
            case let .failure(error):
                failed.append((set.move, error))
            }
        }
        return failed
    }

    /// The viewer's subscriptions (`SUBSCRIBED`, `UNSUBSCRIBED` or `IGNORED`) by subject.
    func viewerSubscriptions(subjectIDs: [String]) async throws -> [String: String] {
        struct Variables: Encodable, Sendable { let ids: [String] }
        struct Response: Decodable, Sendable {
            struct Node: Decodable, Sendable {
                let id: String?
                let viewerSubscription: String?
            }

            let nodes: [Node?]
        }
        let nodes = try await client.query(
            "query($ids: [ID!]!) { nodes(ids: $ids) { ... on Subscribable { id viewerSubscription } } }",
            variables: Variables(ids: subjectIDs),
            as: Response.self
        ).nodes
        var subscriptions: [String: String] = [:]
        for case let node? in nodes {
            if let id = node.id { subscriptions[id] = node.viewerSubscription }
        }
        return subscriptions
    }

    /// Sets each subject to `SUBSCRIBED` or `UNSUBSCRIBED` (only when participating or mentioned).
    func setSubscriptions(_ sets: [(subjectID: String, state: String)]) async -> [Result<Void, any Error>] {
        guard !sets.isEmpty else { return [] }
        if isDryRun("set subscriptions: \(sets.map { "\($0.subjectID) \($0.state)" }.joined(separator: ", "))") {
            return sets.map { _ in .success(()) }
        }
        return await client.mutate(sets.map { set in
            GitHubClient.Mutation(
                field: "updateSubscription", inputType: "UpdateSubscriptionInput",
                input: ["subscribableId": .string(set.subjectID), "state": .string(set.state)]
            )
        }).map { $0.map { _ in } }
    }

    // MARK: Kept from a board being read

    private func hold(_ changes: [BoardChange]) {
        for change in changes { pendingBoardWrites[change.number, default: 0] += 1 }
    }

    private func release(_ changes: [BoardChange], isWritten: Bool = true) {
        for change in changes {
            let left = (pendingBoardWrites[change.number] ?? 1) - 1
            pendingBoardWrites[change.number] = left > 0 ? left : nil
            if isWritten { boardWrites[change.number] = Date() }
        }
    }

    private static let writesLogger = Logger(subsystem: "com.bugenzhao.PRDesk", category: "Board")
}
