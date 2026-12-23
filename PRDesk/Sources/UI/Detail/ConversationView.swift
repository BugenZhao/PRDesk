import AppKit
import SwiftUI

/// The timeline: comment and review cards plus compact event lines, in one web page
/// (`TimelineDocument`) under a native bar of options.
struct ConversationView: View {
    @Environment(AppModel.self) private var model
    let item: Item
    let detail: ItemDetail
    /// Entries by others after this are highlighted as new.
    let previousSeenAt: Date?
    let pages: DetailPages
    /// How wide the conversation is read, in the middle of a wider pane; nil for all of it.
    var readingWidth: CGFloat?

    private var page: WebDocument { pages.timeline }

    @AppStorage("showAutomated") private var showAutomated = false

    var body: some View {
        let document = TimelineDocument(
            item: item, detail: detail, previousSeenAt: previousSeenAt, showAutomated: showAutomated, people: model
        )
        VStack(spacing: 0) {
            toolbar(cardCount: document.cardCount)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(maxWidth: readingWidth ?? .infinity)
                .frame(maxWidth: .infinity)
            Divider()
            WebDocumentView(document: page, key: item.id, payload: document.payload)
                .background(readingWidth == nil ? .clear : Color.pageGround)
        }
        // In the page rather than around it: it scrolls from the margins too, and its scroll bar is
        // at the pane's edge.
        .onChange(of: readingWidth, initial: true) {
            page.setting("width", "PRDesk.setReadingWidth(\(readingWidth.map { "\(Int($0))" } ?? "null"))")
        }
        .onAppear {
            page.loginMenu = { [model] login in Self.loginMenu(login, model: model) }
            page.reactionMenu = { [model] subject in Self.reactionMenu(subject, model: model) }
            page.toggleReaction = { [model] content, subject in model.toggleReaction(content, on: subject) }
        }
        // A link that pointed to a comment of this item (e.g. Yab's tab in front) scrolls to it.
        .onChange(of: model.linkedComment, initial: true) { _, link in pages.reveal(link, in: item) }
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
