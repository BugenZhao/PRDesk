import Foundation
import os

/// The triage board: a GitHub Project whose Status, Priority and Comment fields are the source of
/// truth for triage (SPEC §3.1), and its Pinned field holds the viewer's pins. Its Session field
/// holds links the assistant bot writes (SPEC §3.3), only read here, its Area field the code an
/// item is about. The parity agent's staging PRs on the fork are on it too, for their Session alone
/// (`ForkSession`).
enum BoardQuery {
    static let owner = "vllm-project"
    static let number = 56

    static let items = """
    query($owner: String!, $number: Int!, $after: String) {
      organization(login: $owner) {
        projectV2(number: $number) {
          id
          fields(first: 50) {
            nodes {
              ... on ProjectV2FieldCommon { id name }
              ... on ProjectV2SingleSelectField { options { id name } }
            }
          }
          items(first: 100, after: $after) {
            pageInfo { hasNextPage endCursor }
            nodes {
              ...BoardItemFields
            }
          }
        }
      }
    }
    \(itemFields)
    """

    /// What the app reads of a board item: its content and the fields it cares about.
    private static let itemFields = """
    fragment BoardItemFields on ProjectV2Item {
      id isArchived
      content {
        __typename
        ... on PullRequest { id number repository { nameWithOwner } }
        ... on Issue { id number repository { nameWithOwner } }
      }
      status: fieldValueByName(name: "Status") {
        ... on ProjectV2ItemFieldSingleSelectValue { name updatedAt }
      }
      priority: fieldValueByName(name: "Priority") {
        ... on ProjectV2ItemFieldSingleSelectValue { name }
      }
      comment: fieldValueByName(name: "Comment") {
        ... on ProjectV2ItemFieldTextValue { text }
      }
      session: fieldValueByName(name: "Session") {
        ... on ProjectV2ItemFieldTextValue { text }
      }
      pinned: fieldValueByName(name: "Pinned") {
        ... on ProjectV2ItemFieldSingleSelectValue { name }
      }
      area: fieldValueByName(name: "Area") {
        ... on ProjectV2ItemFieldSingleSelectValue { optionId }
      }
    }
    """

    /// The board items of some issues and PRs, read alone when another device changed them
    /// (`SyncEngine.refreshBoardEntries`); they may be on other projects too.
    static let entries = """
    query($ids: [ID!]!) {
      nodes(ids: $ids) {
        ... on PullRequest { id projectItems(first: 20) { nodes { ...BoardItemFields project { number owner { ... on Organization { login } } } } } }
        ... on Issue { id projectItems(first: 20) { nodes { ...BoardItemFields project { number owner { ... on Organization { login } } } } } }
      }
    }
    \(itemFields)
    """

    struct EntriesVariables: Encodable, Sendable {
        var ids: [String]
    }

    struct EntriesResponse: Decodable, Sendable {
        struct Content: Decodable, Sendable {
            let id: String?
            let projectItems: Nodes<ProjectItem>?
        }

        /// A board item, with the project it is on.
        struct ProjectItem: Decodable, Sendable {
            struct Project: Decodable, Sendable {
                struct Owner: Decodable, Sendable { let login: String? }
                let number: Int
                let owner: Owner?
            }

            let project: Project
            let node: BoardQuery.Project.Node

            var isOnBoard: Bool {
                project.number == BoardQuery.number && project.owner?.login == BoardQuery.owner
            }

            private enum CodingKeys: CodingKey { case project }

            init(from decoder: any Decoder) throws {
                project = try decoder.container(keyedBy: CodingKeys.self).decode(Project.self, forKey: .project)
                node = try BoardQuery.Project.Node(from: decoder)
            }
        }

        let nodes: [Content?]
    }

    struct Variables: Encodable, Sendable {
        var owner = BoardQuery.owner
        var number = BoardQuery.number
        var after: String?
    }

    struct Response: Decodable, Sendable {
        struct Organization: Decodable, Sendable { let projectV2: Project? }
        let organization: Organization?
    }

    struct Project: Decodable, Sendable {
        struct Field: Decodable, Sendable {
            struct Option: Decodable, Sendable { let id: String; let name: String }
            /// Absent for field types the fragments don't cover.
            let id: String?
            let name: String?
            let options: [Option]?
        }

        struct Items: Decodable, Sendable {
            struct PageInfo: Decodable, Sendable { let hasNextPage: Bool; let endCursor: String? }
            let pageInfo: PageInfo
            let nodes: [Node?]
        }

        struct Node: Decodable, Sendable {
            struct Content: Decodable, Sendable {
                struct Repository: Decodable, Sendable { let nameWithOwner: String }
                let id: String?
                let number: Int?
                let repository: Repository?
            }

            struct SelectValue: Decodable, Sendable { let name: String?; let updatedAt: Date? }
            struct TextValue: Decodable, Sendable { let text: String? }
            struct OptionValue: Decodable, Sendable { let optionId: String? }

            let id: String
            let isArchived: Bool
            let content: Content?
            let status: SelectValue?
            let priority: SelectValue?
            let comment: TextValue?
            let session: TextValue?
            let pinned: SelectValue?
            let area: OptionValue?

            /// An item of the main repository; the fork's are no entries (`forkSession`).
            var entry: BoardEntry? {
                guard let content, let contentID = content.id, let number = content.number,
                      content.repository?.nameWithOwner == SyncEngine.repo
                else { return nil }
                return BoardEntry(
                    number: number, itemID: id, contentID: contentID,
                    status: status?.name, statusAt: status?.updatedAt,
                    priority: priority?.name, comment: comment?.text, session: session?.text,
                    pinned: pinned?.name != nil, area: area?.optionId, isArchived: isArchived
                )
            }

            /// The Session of a PR on the parity fork (SPEC §3.2); no other fork's.
            var forkSession: ForkSession? {
                guard !isArchived, let content, let contentID = content.id, content.repository?.nameWithOwner == Parity.repo,
                      let session = session?.text, !session.isEmpty
                else { return nil }
                return ForkSession(itemID: contentID, session: session)
            }
        }

        let id: String
        let fields: Nodes<Field>
        let items: Items
    }

    struct Nodes<T: Decodable & Sendable>: Decodable, Sendable {
        let nodes: [T?]
    }

    /// Ids needed to write to the board.
    struct Schema: Sendable {
        struct SelectField: Sendable {
            var id: String
            /// Option ids by name.
            var options: [String: String]
        }

        var projectID: String
        var status: SelectField?
        var priority: SelectField?
        var area: SelectField?
        var pinned: SelectField?

        init(_ project: Project) {
            projectID = project.id
            var fields: [String: Project.Field] = [:]
            for case let field? in project.fields.nodes {
                if let name = field.name { fields[name] = field }
            }
            func select(_ name: String) -> SelectField? {
                guard let field = fields[name], let id = field.id, let options = field.options else { return nil }
                return SelectField(id: id, options: Dictionary(options.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a }))
            }
            status = select("Status")
            priority = select("Priority")
            area = select("Area")
            pinned = select("Pinned")
        }
    }
}

enum BoardError: LocalizedError {
    case missingProject
    case missingField(String)
    case missingOption(field: String, option: String)
    case notAdded
    /// The Status was written, but the subscription that goes with it was not.
    case subscription(status: String, underlying: String)

    var errorDescription: String? {
        switch self {
        case .missingProject: "Project #\(BoardQuery.number) of \(BoardQuery.owner) was not found."
        case let .missingField(field): "The board has no \(field) field."
        case let .missingOption(field, option): "The board's \(field) field has no \"\(option)\" option."
        case .notAdded: "GitHub didn't put it on the board."
        case let .subscription(status, underlying):
            "The board now says \(status), but GitHub notifications weren't changed: \(underlying)"
                + (underlying.contains("notifications") ? "\n\nAdd the scope with `gh auth refresh -h github.com -s notifications`, then relaunch." : "")
        }
    }
}

extension SyncEngine {
    /// Fetches the whole board, caches it and returns the content ids of open items on it, so they
    /// can be refreshed even when no tracking search finds them.
    func syncBoard() async throws -> [String] {
        let startedAt = Date()
        var entries: [BoardEntry] = []
        var forkSessions: [ForkSession] = []
        var after: String?
        var pages = 0
        repeat {
            let response = try await client.query(BoardQuery.items, variables: BoardQuery.Variables(after: after), as: BoardQuery.Response.self)
            guard let project = response.organization?.projectV2 else { throw BoardError.missingProject }
            if after == nil { boardSchema = BoardQuery.Schema(project) }
            entries += project.items.nodes.compactMap { $0?.entry }
            forkSessions += project.items.nodes.compactMap { $0?.forkSession }
            after = nextPageCursor(
                hasNextPage: project.items.pageInfo.hasNextPage, endCursor: project.items.pageInfo.endCursor, after: after, pages: &pages, limit: 100
            )
        } while after != nil
        // Writes made while the board was being read would be undone by what it read.
        let recent = recentlyWritten(before: startedAt)
        let previous = try await db.replaceBoard(entries, keeping: recent, forkSessions: forkSessions)
        // The first read has nothing to compare with; only the primary device follows changes.
        if !previous.isEmpty, DeviceRole.current.runsRules {
            await followStatusChanges(entries.filter { !recent.contains($0.number) }, previous: previous)
        }
        return entries.filter { !$0.isForeign && !$0.isArchived }.map(\.contentID)
    }

    private static let boardWriteGrace: TimeInterval = 10

    /// The items the app is writing, or wrote so shortly before `date` that a read since may not say.
    private func recentlyWritten(before date: Date) -> Set<Int> {
        Set(boardWrites.filter { $0.value > date.addingTimeInterval(-Self.boardWriteGrace) }.keys).union(pendingBoardWrites.keys)
    }

    /// Reads the board entries of these items alone, for another device's change to them
    /// (`CloudHints`), rather than the whole board; the primary device follows a new Status as it
    /// would after a read of the whole board. An item no longer on the board is left to that.
    func refreshBoardEntries(contentIDs: [String]) async throws {
        let response = try await client.query(
            BoardQuery.entries, variables: BoardQuery.EntriesVariables(ids: contentIDs), as: BoardQuery.EntriesResponse.self
        )
        let recent = recentlyWritten(before: Date())
        var entries: [BoardEntry] = []
        var previous: [Int: BoardEntry] = [:]
        for case let content? in response.nodes {
            for case let item? in content.projectItems?.nodes ?? [] where item.isOnBoard {
                guard var entry = item.node.entry, !recent.contains(entry.number) else { continue }
                let old = try await db.boardEntry(number: entry.number)
                // As `AppDatabase.replaceBoard`: the same option set again may leave GitHub's time.
                if let old, old.status == entry.status, let at = old.statusAt, at > entry.statusAt ?? .distantPast {
                    entry.statusAt = at
                }
                guard entry != old else { continue }
                previous[entry.number] = old
                try await db.saveBoardEntry(entry)
                entries.append(entry)
            }
        }
        if !entries.isEmpty, DeviceRole.current.runsRules {
            await followStatusChanges(entries, previous: previous)
        }
    }

    func schema() async throws -> BoardQuery.Schema {
        if let boardSchema { return boardSchema }
        _ = try await syncBoard()
        guard let boardSchema else { throw BoardError.missingProject }
        return boardSchema
    }

    /// Follows Status changes made outside the app (on the web) with the subscription, as
    /// `send` does for the app's own. Only a change counts, so a subscription changed by hand
    /// on GitHub afterwards stands. Done is set by the board's workflow, not a triage decision.
    private func followStatusChanges(_ entries: [BoardEntry], previous: [Int: BoardEntry]) async {
        let moves = entries.compactMap { entry -> StatusMove? in
            guard !entry.isForeign, !entry.isArchived, entry.status != "Done" else { return nil }
            let before = previous[entry.number]
            guard before?.isForeign != true, before?.triage != entry.triage else { return nil }
            return StatusMove(number: entry.number, contentID: entry.contentID, from: before?.triage, to: entry.triage)
        }
        for (move, error) in await followSubscriptions(moves) {
            Self.boardLogger.error("Failed to follow the Status of #\(move.number) with its subscription: \(String(describing: error), privacy: .public)")
        }
    }

    /// Keeps Attic items unsubscribed: GitHub subscribes the viewer again on a mention or review
    /// request, after which every comment would notify, on the web and by mail too. Nothing wakes an
    /// Attic item to undo that by hand (as `s` does for a woken Shelf item), so a notification of that
    /// kind newer than the last check has the subscription looked at and, if subscribed, turned
    /// off again. A subscription the viewer turns back on by hand stands until the next such
    /// notification.
    func keepMutedQuiet(_ notes: [InboxNote]) async {
        var latest: [Int: InboxNote] = [:]
        for note in notes where note.isUpstream && Self.subscribingReasons.contains(note.reason) {
            if note.updatedAt > latest[note.number]?.updatedAt ?? .distantPast { latest[note.number] = note }
        }
        for (number, note) in latest {
            let at = note.updatedAt
            do {
                guard let entry = try await db.boardEntry(number: number), entry.triage == .muted else { continue }
                let checked = try await db.state(entry.contentID)?.quietCheckedAt
                guard at > max(entry.statusAt ?? .distantPast, checked ?? .distantPast) else { continue }
                if try await viewerSubscriptions(subjectIDs: [entry.contentID])[entry.contentID] == "SUBSCRIBED" {
                    // Recording the check would keep a real run from acting on it.
                    if isDryRun("unsubscribe from Attic #\(number) again after a \(note.reason) notification") { continue }
                    for result in await setSubscriptions([(entry.contentID, "UNSUBSCRIBED")]) { try result.get() }
                    Self.boardLogger.notice("Unsubscribed from Attic #\(number) again after a \(note.reason, privacy: .public) notification")
                }
                try await db.updateState(entry.contentID) { $0.quietCheckedAt = at }
            } catch {
                Self.boardLogger.error("Failed to keep Attic #\(number) unsubscribed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Notification reasons for which GitHub subscribes the viewer to the thread.
    private static let subscribingReasons: Set = ["mention", "team_mention", "review_requested"]

    private static let boardLogger = Logger(subsystem: "com.bugenzhao.PRDesk", category: "Board")
}
