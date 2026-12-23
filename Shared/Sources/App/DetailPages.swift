import SwiftUI

/// The detail's web pages and what the Commits tab shows, kept above the panes: the detail moves
/// (beside the list or over the whole window on the Mac, between columns on an iPad), and the
/// pages with their scroll positions and loaded diffs, and the range picked, must outlive that.
@MainActor
final class DetailPages {
    let timeline = WebDocument(kind: .timeline)
    let commits = WebDocument(kind: .files)
    var all: [WebDocument] { [timeline, commits] }

    /// The link to a comment the conversation has scrolled to: not again as the detail moves.
    private var revealedComment: ItemLink?
    private var latestReview: CommitsState?
    private var latestConversation: ConversationState?

    /// Scrolls the conversation of `item` to the comment a link pointed to, once per link.
    func reveal(_ link: ItemLink?, in item: Item) {
        guard link != revealedComment else { return }
        revealedComment = link
        if let link, let fragment = link.anchor, link.key == item.repoNumber {
            timeline.reveal(fragment: fragment, key: item.id)
        }
    }

    /// What the Commits tab shows of a PR: the same for as long as it is the one shown, and new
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
    var filter = ConversationOutline.Filter.all
    var folded: Set<String> = []
    /// The outline is out in a popover or a sheet, where there is no room for it beside the page.
    var showsOutline = false

    init(itemID: Item.ID, page: WebDocument) {
        self.itemID = itemID
        self.page = page
        page.entryReached = { [weak self] key, id in
            guard let self, key == self.itemID, currentEntry != id else { return }
            currentEntry = id
        }
        // The page may be at this item already, and says where it is only when that changes.
        page.run("PRDesk.reportCurrentEntry(true)")
    }

    /// Goes to a node and opens the card it is in.
    func open(_ id: String) {
        guard let literal = WebDocument.jsonLiteral(id) else { return }
        page.run("PRDesk.openEntry(\(literal))")
    }

    /// Goes to the next comment or thread in sight, or (-1) to the start of the one being read or
    /// the one before it.
    func step(_ offset: Int) { page.run("PRDesk.stepEntry(\(offset))") }
}

/// The Commits tab's state for one PR.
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
    }

    let itemID: Item.ID
    let page: WebDocument

    /// Selected rows of the commit list; empty means the preset.
    var selection: Set<String> = []
    /// The chosen preset; nil for the default.
    var preset: CommitHistory.Preset?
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

    /// The link to one of the PR's commits (or its changes) last followed: not again as the detail
    /// moves, which would undo what was picked since.
    @ObservationIgnored var followedLink: ItemLink?

    /// The PR's last update the Viewed marks were fetched for.
    @ObservationIgnored private var marksVersion: Date?

    init(itemID: Item.ID, page: WebDocument) {
        self.itemID = itemID
        self.page = page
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

    /// Marks the file being read viewed, which folds it, and goes to the next.
    func viewFileAndStep() { page.run("PRDesk.viewFileAndStep()") }
}
