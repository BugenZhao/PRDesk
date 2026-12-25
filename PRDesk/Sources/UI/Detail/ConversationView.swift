import AppKit
import SwiftUI

/// The timeline: comment and review cards plus compact event lines, in one web page
/// (`TimelineDocument`) under a native bar of options, over the composer, with its outline beside.
/// In the focus the composer is beside it too, on the other side, where the window has the room.
///
/// The document takes long to make, all the more for a long conversation: it is made here, where
/// nothing goes by the width, or it was made anew for every step of the pane's divider.
struct ConversationView: View {
    @Environment(AppModel.self) private var model
    let item: Item
    let detail: ItemDetail
    /// Entries by others after this are highlighted as new.
    let previousSeenAt: Date?
    let pages: DetailPages
    /// How wide the conversation is read, in the middle of a wider pane; nil for all of it.
    var readingWidth: CGFloat?
    /// The outline's place is kept, and the outline, which takes the longest to make, comes later.
    var holdsOutline = false

    @AppStorage("showAutomated") private var showAutomated = false

    /// The link last followed, if it is to this item.
    private var opened: OpenedLink? { model.openedLink.flatMap { $0.link.key == item.repoNumber ? $0 : nil } }

    var body: some View {
        ConversationLayout(
            document: TimelineDocument(
                item: item, detail: detail, previousSeenAt: previousSeenAt, showAutomated: showAutomated,
                linked: opened?.link.place, people: model
            ),
            item: item, detail: detail, pages: pages, opened: opened, readingWidth: readingWidth, holdsOutline: holdsOutline
        )
    }
}

/// The conversation's parts, laid out by the width there is.
private struct ConversationLayout: View {
    @Environment(AppModel.self) private var model
    let document: TimelineDocument
    let item: Item
    let detail: ItemDetail
    let pages: DetailPages
    let opened: OpenedLink?
    let readingWidth: CGFloat?
    let holdsOutline: Bool

    private var page: WebDocument { pages.timeline }
    private var state: ConversationState { pages.conversation(of: item) }

    @AppStorage("showAutomated") private var showAutomated = false
    @AppStorage("showsOutline") private var showsOutline = true
    @State private var width: CGFloat = 0
    private var hasRoomForOutline: Bool { width >= CommitsState.widthForTree }
    private var isOutlineBeside: Bool { showsOutline && hasRoomForOutline }

    /// This is the pane's, with the focus over it. The inspector keeps what was in it when it is put
    /// away, and a hidden composer went on taking ⌘↩: it sent its own text, not the one in sight. Made
    /// again as the focus goes, it also has what was written there.
    private var isUnderFocus: Bool { readingWidth == nil && DetailFocus.shared.isOn && !DetailFocus.shared.isLeaving }

    private static let composerWidth: CGFloat = 300
    /// The least margin on each side of what is read.
    private static let margin: CGFloat = 26
    /// The composer has a column of its own: in the focus, as long as what is read keeps its width.
    private var isComposerBeside: Bool {
        guard let readingWidth else { return false }
        return width - Self.composerWidth - (showsOutline ? CommitsState.treeWidth : 0) >= readingWidth + 2 * Self.margin
    }
    /// The composer's column, with its divider.
    private var composerInset: CGFloat { isComposerBeside ? Self.composerWidth + 1 : 0 }

    /// What is left empty before the page's middle, so that what is read is in the window's, under the
    /// tabs, and not in that of what the composer leaves; less where it would come to the composer.
    /// The page does the same by its own width (`setReadingWidth`), which it has at every step.
    private var readingOffset: CGFloat {
        guard let readingWidth, isComposerBeside else { return 0 }
        return max(0, min(composerInset, width - composerInset - readingWidth - 2 * Self.margin))
    }

    /// What the outline takes of the page's width: nothing where the margin beside what is read is
    /// as wide, and the page then stays where it is with the outline or without. Beside the composer
    /// it always is (`isComposerBeside`).
    private var outlineInset: CGFloat {
        let margin = readingWidth.map { (width - $0) / 2 } ?? 0
        return isOutlineBeside && !isComposerBeside && margin < CommitsState.treeWidth ? CommitsState.treeWidth : 0
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbar(cardCount: document.cardCount)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: readingWidth ?? .infinity)
                    .frame(maxWidth: .infinity)
                    .padding(.leading, max(outlineInset, Self.margin + readingOffset))
                    .padding(.trailing, readingWidth == nil ? 0 : Self.margin)
                    .overlay(alignment: .leading) { outlineButton.padding(.leading, 10) }
                    .padding(.vertical, 5)
                Divider()
                VStack(spacing: 0) {
                    // In the page rather than around it: it scrolls from the margins too, and its scroll
                    // bar is at the pane's edge.
                    WebDocumentView(document: page, key: item.id, payload: document.payload, readingWidth: readingWidth, trailingColumn: composerInset)
                    if !isComposerBeside, !isUnderFocus {
                        Divider().padding(.leading, isOutlineBeside ? CommitsState.treeWidth - outlineInset : 0)
                        ComposerView(item: item, detail: detail)
                            .frame(maxWidth: readingWidth ?? .infinity)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.leading, outlineInset)
                .overlay(alignment: .leading) {
                    if isOutlineBeside {
                        HStack(spacing: 0) {
                            Group {
                                if holdsOutline { Color.clear } else { OutlineView(state: state).id(item.id) }
                            }
                            .frame(width: CommitsState.treeWidth)
                            Divider()
                        }
                        .transition(.move(edge: .leading))
                    }
                }
            }
            .slidesTree(showsOutline)
            if isComposerBeside {
                Divider()
                ComposerView(item: item, detail: detail, isColumn: true).frame(width: Self.composerWidth)
            }
        }
        // In the pane only whether the outline fits is asked, and the steps between change nothing.
        .onGeometryChange(for: CGFloat.self) { [readingWidth] in
            readingWidth == nil ? ($0.size.width >= CommitsState.widthForTree ? CommitsState.widthForTree : 0) : $0.size.width
        } action: { width = $0 }
        .onChange(of: document.outline, initial: true) { _, outline in state.outline = outline }
        .onAppear {
            page.loginMenu = { [model] login in Self.loginMenu(login, model: model) }
            page.reactionMenu = { [model] subject in Self.reactionMenu(subject, model: model) }
            page.toggleReaction = { [model] content, subject in model.toggleReaction(content, on: subject) }
        }
        // A link to a place in this item (e.g. Yab's tab in front) goes there.
        .followsLink(opened, to: document.linkedPlace, detail: detail, state: state)
        .tellsInSight(state, of: item)
    }

    /// The outline, beside the page where there is room, else in a popover; as the file tree's.
    private var outlineButton: some View {
        @Bindable var state = state
        return Button {
            if hasRoomForOutline { showsOutline.toggle() } else { state.showsOutline.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .foregroundStyle(isOutlineBeside ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondaryText))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.caption)
        .controlSize(.small)
        .help(isOutlineBeside ? "Hide the outline" : "Show the outline")
        .accessibilityLabel("Outline")
        .popover(isPresented: $state.showsOutline, arrowEdge: .bottom) {
            OutlineView(state: state) { state.showsOutline = false }
                .frame(width: 340, height: 440)
        }
    }

    private func toolbar(cardCount: Int) -> some View {
        HStack(spacing: 10) {
            Toggle("Show automated", isOn: $showAutomated)
                .toggleStyle(.checkbox)
                .help("Bots and agent accounts (such as vllm-agent), and comments that only run commands, like @codex review or /ci")
            Text("\(cardCount) comment\(cardCount == 1 ? "" : "s")")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Expand all") { page.run("PRDesk.setAllCards(true)") }
            Button("Collapse all") { page.run("PRDesk.setAllCards(false)") }
        }
        .font(.caption)
        .controlSize(.small)
        .buttonStyle(.link)
    }

    /// The reactions to add on a comment, review or description, the viewer's own checked (picking
    /// one of those takes it back).
    private static func reactionMenu(_ subjectID: String, model: AppModel) -> NSMenu? {
        guard let reactions = model.detail?.reactions(on: subjectID) else { return nil }
        let menu = NSMenu()
        for content in Reaction.Content.allCases {
            let reacted = reactions.contains { $0.content == content && $0.viewerHasReacted }
            menu.addItem(ClosureMenuItem("\(content.emoji)  \(content.name)", state: reacted ? .on : .off) {
                model.toggleReaction(content, on: subjectID)
            })
        }
        return menu
    }

    /// Right-clicking a person: set their affiliation, or open or copy their profile.
    private static func loginMenu(_ login: String, model: AppModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(AffiliationMenu.item("Affiliation", for: [login], model: model))
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Open Profile on GitHub") { AppModel.openProfile(login) })
        menu.addItem(ClosureMenuItem("Copy Username") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(login, forType: .string)
        })
        return menu
    }
}
