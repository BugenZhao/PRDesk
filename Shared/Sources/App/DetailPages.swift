import SwiftUI

/// The detail's web pages and what the Changes tab shows, kept above the panes: the detail moves
/// (beside the list or over the whole window on the Mac, between columns on an iPad), and the
/// pages with their scroll positions and loaded diffs, the range picked, and what is being written
/// must outlive that.
@MainActor
final class DetailPages {
    let timeline = WebDocument(kind: .timeline)
    let commits = WebDocument(kind: .files)
    var all: [WebDocument] { [timeline, commits] }
    let composer = ComposerSession()

    private var latestReview: CommitsState?
    private var latestConversation: ConversationState?

    /// What the Changes tab shows of a PR: the same for as long as it is the one shown, and new
    /// for another, so a selection and a range don't carry over.
    func review(of item: Item) -> CommitsState {
        if let latestReview, latestReview.itemID == item.id { return latestReview }
        let review = CommitsState(itemID: item.id, page: commits)
        latestReview = review
        return review
    }

    /// The outline of an item's conversation, kept as `review(of:)` is.
    func conversation(of item: Item) -> ConversationState {
        if let latestConversation, latestConversation.itemID == item.id { return latestConversation }
        let conversation = ConversationState(itemID: item.id, page: timeline)
        latestConversation = conversation
        return conversation
    }
}

/// The conversation's outline for one item: the tree, and where the page is in it.
@MainActor
@Observable
final class ConversationState {
    let itemID: Item.ID
    let page: WebDocument

    var outline = ConversationOutline()
    /// The entry being read: the one at the top of the page, which says so.
    private(set) var currentEntry: String?
    var folded: Set<String> = []
    /// The new entries read since, and how new they were then: a later reply makes one new again.
    private var seen: [String: Date] = [:]
    /// The outline is out in a popover or a sheet, where there is no room for it beside the page.
    var showsOutline = false

    /// The link last followed here, or given up: not again as the detail moves.
    @ObservationIgnored private var followedLink: OpenedLink.ID?
    /// The link the detail was fetched again for.
    @ObservationIgnored private var refetchedFor: OpenedLink.ID?

    init(itemID: Item.ID, page: WebDocument) {
        self.itemID = itemID
        self.page = page
        page.entryReached = { [weak self] key, id in
            guard let self, key == self.itemID, currentEntry != id else { return }
            currentEntry = id
        }
        page.entriesSeen = { [weak self] key, entries in
            guard let self, key == self.itemID else { return }
            for (id, date) in entries where seen[id].map({ $0 < date }) ?? true { seen[id] = date }
        }
        // The page may be at this item already, and says where it is only when that changes.
        page.run("PRDesk.reportCurrentEntry(true)")
    }

    /// New since the item was last open, and not read since.
    func isNew(_ node: ConversationOutline.Node) -> Bool {
        guard let newAt = node.newAt else { return false }
        return seen[node.id].map { $0 < newAt } ?? true
    }

    /// Goes to a node and opens the card it is in; a new one then counts as read.
    func open(_ node: ConversationOutline.Node) {
        guard let literal = WebDocument.jsonLiteral(node.id) else { return }
        page.run("PRDesk.openEntry(\(literal))")
    }

    /// Goes to the place a link names, once. One the detail doesn't have (`place` nil) may be newer
    /// than the detail, which is then fetched, once; still not in it, it isn't shown here.
    func follow(_ opened: OpenedLink, to place: TimelineDocument.Place?, detailFrom fetchedAt: Date, model: AppModel) {
        guard opened.link.place != nil, followedLink != opened.id else { return }
        if let place {
            followedLink = opened.id
            page.reveal(["block": place.block, "part": place.part ?? ""], key: itemID)
        } else if case .mention = opened.link.place {
            // Not known yet (`AppModel.findMention`).
        } else if fetchedAt > opened.at {
            followedLink = opened.id
        } else if refetchedFor != opened.id, model.detailState != .loading {
            refetchedFor = opened.id
            model.loadDetail(force: true)
        }
    }

    /// Goes to the next comment or thread in sight, or (-1) to the start of the one being read or
    /// the one before it.
    func step(_ offset: Int) { page.run("PRDesk.stepEntry(\(offset))") }
}

/// The Changes tab's state for one PR.
@MainActor
@Observable
final class CommitsState {
    struct Loaded {
        var range: CommitRange
        var files: [PullFile]
        /// The same, for the file tree.
        var changes: [ChangedFile]
        var payload: String
        /// The lines of tests among them (`TestCode`).
        var testAdditions: Int
        var testDeletions: Int
        /// The commit whose files these are as it leaves them.
        var head: String?
        /// The page on GitHub that has them all.
        var filesURL: String
    }

    let itemID: Item.ID
    let page: WebDocument

    /// Selected rows of the commit list; empty means the preset.
    var selection: Set<String> = [] {
        didSet { if !selection.isEmpty { linkedRange = nil } }
    }
    /// The chosen preset; nil for the default.
    private(set) var preset: CommitHistory.Preset?
    /// What a link shows that no rows of the list make up: a commit pushed over since, say.
    private(set) var linkedRange: CommitRange?
    var loaded: Loaded?
    var error: String?
    /// Merges whose diff the user asked for anyway.
    var shownMerges: Set<String> = []

    /// The file being read, by path: the one at the top of the page, which says so.
    var currentFile: String?
    /// The file tree's: what it is filtered by, and the folders folded.
    var fileFilter = ""
    var foldedFolders: Set<String> = []
    /// The tree is out in a popover or a sheet, where there is no room for it beside the diff.
    var showsFiles = false

    /// The link to the PR's changes last followed: not again as the detail moves, which would undo
    /// what was picked since.
    @ObservationIgnored var followedLink: OpenedLink.ID?

    /// The PR's last update the Viewed marks were fetched for.
    @ObservationIgnored private var marksVersion: Date?

    init(itemID: Item.ID, page: WebDocument) {
        self.itemID = itemID
        self.page = page
    }

    func show(_ preset: CommitHistory.Preset?) {
        selection = []
        linkedRange = nil
        self.preset = preset
    }

    func show(_ pick: CommitHistory.Pick) {
        show(nil)
        switch pick {
        case .all: break
        case let .rows(ids): selection = ids
        case let .range(range): linkedRange = range
        }
    }

    /// Fetches the PR's Viewed marks, again only after an update: the tab's view is made anew with
    /// each move into the focus and out of it, and asked every time, which was a request each. The
    /// fetch isn't the view's, or one gone meanwhile would drop it for the next to repeat.
    func loadMarks(of item: Item, model: AppModel) {
        guard marksVersion != item.updatedAt else { return }
        marksVersion = item.updatedAt
        Task {
            if await !model.loadViewedFiles(for: item), marksVersion == item.updatedAt { marksVersion = nil }
        }
    }

    // MARK: Files

    /// How wide the tab has to be to have the file tree beside the diff, and how wide that is.
    nonisolated static let widthForTree: CGFloat = 900
    #if os(macOS)
        static let treeWidth: CGFloat = 270
    #else
        static let treeWidth: CGFloat = 300
    #endif

    /// Goes to a file and opens it, folded or not: it was asked for.
    func openFile(_ path: String) {
        guard let literal = WebDocument.jsonLiteral(path) else { return }
        page.run("PRDesk.openFile(\(literal))")
    }

    /// Goes to the next file of the diff, or (-1) to the start of the one being read or the one
    /// before it.
    func stepFile(_ offset: Int) { page.run("PRDesk.stepFile(\(offset))") }

    /// Marks the current file viewed, which folds it, and goes to the next that isn't.
    func viewFileAndStep() { page.run("PRDesk.viewFileAndStep()") }

    /// Ticks or clears a file's Viewed box, as a click on it does.
    func toggleViewed(_ path: String) {
        guard let literal = WebDocument.jsonLiteral(path) else { return }
        page.run("PRDesk.toggleViewed(\(literal))")
    }

    /// Goes to a file and shows all of it, not the changes alone.
    func showWholeFile(_ path: String) {
        guard let literal = WebDocument.jsonLiteral(path) else { return }
        page.run("PRDesk.showWholeFile(\(literal))")
    }

    #if os(macOS)
        /// Where the diff on screen is being read, for Zed: the lines selected, else the first in
        /// sight of the current file.
        func placeBeingRead() async -> CodePlace? {
            guard page.loadedWebView?.window != nil else { return nil }
            let read = try? await page.webView.evaluateJavaScript("PRDesk.placeBeingRead()") as? [String: Any]
            return place(path: read?["path"] as? String, line: read?["line"] as? Int)
        }

        /// A file of the diff shown; without the file if the change deletes it.
        func place(path: String?, line: Int? = nil) -> CodePlace? {
            guard let loaded, let head = loaded.head else { return nil }
            let isThere = loaded.changes.contains { $0.path == path && $0.status != "removed" }
            return CodePlace(commit: head, path: isThere ? path : nil, line: isThere ? line : nil)
        }
    #endif
}
