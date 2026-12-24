import AppKit
import SwiftUI

/// What can be done with items, as a menu with each command's key beside it: a list row's context
/// menu, and in the focus, where the list is out of sight, behind the detail's ⋯.
@MainActor
final class ItemContextMenu: NSObject, NSMenuDelegate {
    private let model: AppModel
    /// The items it is for, asked for as it opens and as a command is picked.
    private let targets: () -> [ItemRow]
    private(set) lazy var menu = makeMenu()

    init(model: AppModel, targets: @escaping () -> [ItemRow]) {
        self.model = model
        self.targets = targets
    }

    private struct MenuAction {
        var title: String
        var action: ItemAction
        /// An SF Symbol; Grok Bot requests have their emoji in the title instead.
        var symbol: String?
        /// The list's single-key shortcut, shown beside the item, or none.
        var key: String
        /// Shown instead of the item before it while ⌥ is held, with the shortcut ⌥`key`.
        var isAlternate = false
    }

    /// The menu's commands that take an item, tagged by their index. In groups as the iPad's menu
    /// (`ItemMenu`), laid out in `makeMenu`: where else the item is; what I make of it
    /// (read, pin, then Status, Priority and Area as submenus); the PR on GitHub (draft or ready,
    /// Request Review); what it is tied to (its linked PR, its author); the bots.
    private static let menuActions: [MenuAction] = [
        MenuAction(title: "Open on GitHub", action: .openInBrowser, symbol: "arrow.up.right", key: "o"),
        MenuAction(title: "Open Agent Session", action: .openSession, symbol: "terminal", key: "t"),
        MenuAction(title: "Open in Zed", action: .openInZed, symbol: "chevron.left.forwardslash.chevron.right", key: "z"),
        MenuAction(title: "Mark as Read / Unread", action: .toggleRead, symbol: "envelope.open", key: "n"),
        MenuAction(title: "Pin / Unpin", action: .togglePin, symbol: "pin", key: "p"),
        MenuAction(title: "Desk", action: .triage(.working), symbol: "hammer", key: "w"),
        MenuAction(title: "Tray", action: .triage(.backlog), symbol: "tray", key: "b"),
        MenuAction(title: "Shelf", action: .triage(.skipped), symbol: "books.vertical", key: "s"),
        MenuAction(title: "Attic", action: .triage(.muted), symbol: "shippingbox", key: "m"),
        MenuAction(title: Priority.high.optionName, action: .priority(.high), symbol: Priority.high.symbol, key: "1"),
        MenuAction(title: Priority.medium.optionName, action: .priority(.medium), symbol: Priority.medium.symbol, key: "2"),
        MenuAction(title: Priority.low.optionName, action: .priority(.low), symbol: Priority.low.symbol, key: "3"),
        MenuAction(title: "No Priority", action: .priority(nil), symbol: "xmark", key: "0"),
        MenuAction(title: "Go to Linked PR", action: .openLinked, symbol: "arrow.left.arrow.right", key: "l"),
        MenuAction(title: "Open Author's Profile", action: .openAuthorProfile, symbol: "person.crop.circle", key: "u"),
        MenuAction(title: "👀 Investigate", action: .sendToBot(.investigate), key: ""),
        MenuAction(title: "👀 Investigate…", action: .sendToBot(.investigate, withNote: true), key: "", isAlternate: true),
        MenuAction(title: "🔥 Track", action: .sendToBot(.track), key: ""),
        MenuAction(title: "🔥 Track…", action: .sendToBot(.track, withNote: true), key: "", isAlternate: true),
        MenuAction(title: "🫴 Adopt", action: .sendToBot(.adopt), key: ""),
        MenuAction(title: "🫴 Adopt…", action: .sendToBot(.adopt, withNote: true), key: "", isAlternate: true),
        MenuAction(title: "🚀 Merge…", action: .sendToBot(.merge), key: "r"),
    ]
    /// `menuActions` by group.
    private static let placeActions = 0 ..< 3
    private static let markActions = 3 ..< 5
    private static let statusActions = 5 ..< 9
    private static let priorityActions = 9 ..< 13
    private static let relatedActions = 13 ..< 15
    private static let botActions = 15 ..< menuActions.count

    private lazy var statusItem = Self.submenuItem("Status", symbol: "square.stack")
    private lazy var priorityItem = Self.submenuItem("Priority", symbol: "exclamationmark")

    private static func submenuItem(_ title: String, symbol: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        let menu = NSMenu()
        menu.autoenablesItems = false
        item.submenu = menu
        return item
    }

    /// Hidden with the draft toggle and Request Review, when no right-clicked row is an open PR.
    private let pullRequestSeparator = NSMenuItem.separator()
    /// The board's areas, then none; each item's tag is its index in `Area.allCases`, or -1.
    private lazy var areaItem: NSMenuItem = {
        let item = NSMenuItem(title: "Area", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        let menu = NSMenu()
        for (index, area) in Area.allCases.enumerated() {
            menu.addItem(areaMenuItem(area.name, tag: index))
        }
        menu.addItem(.separator())
        menu.addItem(areaMenuItem("No Area", tag: -1))
        menu.autoenablesItems = false
        item.submenu = menu
        return item
    }()

    private func areaMenuItem(_ title: String, tag: Int) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(performAreaAction(_:)), keyEquivalent: "")
        item.tag = tag
        item.target = self
        return item
    }

    /// Its submenu is made when the menu opens, for the authors right-clicked.
    private let affiliationItem: NSMenuItem = {
        let item = NSMenuItem(title: "Author's Affiliation", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "building.2", accessibilityDescription: nil)
        item.submenu = NSMenu()
        return item
    }()

    /// Ready for Review or Convert to Draft (Resume or Park on a staging PR), as the first
    /// right-clicked PR has it; hidden when none is an open PR. Set when the menu opens.
    private lazy var draftItem: NSMenuItem = {
        let item = NSMenuItem(title: "", action: #selector(toggleClickedDrafts), keyEquivalent: "")
        item.target = self
        return item
    }()

    /// The people the viewer hands PRs to, each checked where already asked, then Other…;
    /// hidden when no right-clicked row is an open PR. Made when the menu opens.
    private let reviewItem: NSMenuItem = {
        let item = NSMenuItem(title: "Request Review", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "person.badge.plus", accessibilityDescription: nil)
        item.submenu = NSMenu()
        return item
    }()

    private func makeReviewMenu(for targets: [ItemRow]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for login in model.reviewers {
            let item = NSMenuItem(title: login, action: #selector(requestReviewOfLogin(_:)), keyEquivalent: "")
            item.representedObject = login
            item.target = self
            // macOS 27 hides menu items' images unless told otherwise; a face is the point here.
            if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
            if let avatar = AvatarCache.shared.cachedMenuAvatar(for: login) {
                item.image = avatar
            } else {
                item.image = NSImage(systemSymbolName: "person.crop.circle", accessibilityDescription: nil)
                // Filled in once loaded, even while the menu is open.
                Task { @MainActor [weak item] in
                    if let avatar = await AvatarCache.shared.menuAvatar(for: login) { item?.image = avatar }
                }
            }
            let open = targets.filter { $0.item.kind == .pullRequest && $0.item.isOpen }
            let applies = open.filter { !sameLogin($0.item.author, login) }
            let asked = applies.count(where: { row in row.item.reviewRequests.contains { sameLogin($0, login) } })
            item.state = asked == 0 ? .off : asked == applies.count ? .on : .mixed
            item.isEnabled = !applies.isEmpty
            menu.addItem(item)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let other = NSMenuItem(title: "Other…", action: #selector(requestReviewOfOther), keyEquivalent: "")
        other.target = self
        menu.addItem(other)
        return menu
    }

    private func actionItem(_ index: Int) -> NSMenuItem {
        let entry = Self.menuActions[index]
        let item = NSMenuItem(title: entry.title, action: #selector(performMenuAction(_:)), keyEquivalent: entry.key)
        item.keyEquivalentModifierMask = entry.isAlternate ? [.option] : []
        item.isAlternate = entry.isAlternate
        item.image = entry.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        item.tag = index
        item.target = self
        return item
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ indices: Range<Int>, to menu: NSMenu) {
            for index in indices { menu.addItem(actionItem(index)) }
        }
        add(Self.placeActions, to: menu)
        // An item of its own: its key has modifiers, and it goes through the table's Copy.
        let copy = NSMenuItem(title: "Copy Link", action: #selector(copyClickedLinks), keyEquivalent: "c")
        copy.keyEquivalentModifierMask = [.command, .shift]
        copy.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
        copy.target = self
        menu.addItem(copy)
        menu.addItem(.separator())

        add(Self.markActions, to: menu)
        add(Self.statusActions, to: statusItem.submenu!)
        menu.addItem(statusItem)
        add(Self.priorityActions.dropLast(), to: priorityItem.submenu!)
        priorityItem.submenu!.addItem(.separator())
        add(Self.priorityActions.suffix(1), to: priorityItem.submenu!)
        menu.addItem(priorityItem)
        menu.addItem(areaItem)
        menu.addItem(.separator())

        menu.addItem(draftItem)
        menu.addItem(reviewItem)
        menu.addItem(pullRequestSeparator)

        add(Self.relatedActions, to: menu)
        menu.addItem(affiliationItem)
        menu.addItem(.separator())

        add(Self.botActions, to: menu)
        menu.delegate = self
        // Merge is disabled for rows it doesn't apply to; see `menuNeedsUpdate`.
        menu.autoenablesItems = false
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let targets = targets()
        for item in menu.items { item.isHidden = targets.isEmpty }
        let authors = targets.compactMap(\.item.author)
        affiliationItem.isHidden = authors.isEmpty
        if !authors.isEmpty { affiliationItem.submenu = AffiliationMenu.make(for: authors, model: model) }
        let openPRs = targets.filter { $0.item.kind == .pullRequest && $0.item.isOpen }
        reviewItem.isHidden = openPRs.isEmpty
        if !openPRs.isEmpty { reviewItem.submenu = makeReviewMenu(for: targets) }
        let toggle = targets.lazy.compactMap(\.item.draftToggle).first
        draftItem.isHidden = toggle == nil
        pullRequestSeparator.isHidden = draftItem.isHidden && reviewItem.isHidden
        if let toggle {
            draftItem.title = toggle.title
            draftItem.toolTip = toggle.help
            draftItem.image = switch toggle.icon {
            case let .asset(name): NSImage(named: name)
            case let .symbol(name): NSImage(systemSymbolName: name, accessibilityDescription: nil)
            }
        }
        // Check what all targets share; a dash when only some do.
        func state(_ matches: (ItemRow) -> Bool) -> NSControl.StateValue {
            let count = targets.count(where: matches)
            return count == 0 ? .off : count == targets.count ? .on : .mixed
        }
        for item in areaItem.submenu?.items ?? [] where item.action == #selector(performAreaAction(_:)) {
            let area = Self.area(tagged: item.tag)
            item.state = state { $0.area == area }
        }
        let actionItems = menu.items + (statusItem.submenu?.items ?? []) + (priorityItem.submenu?.items ?? [])
        for item in actionItems where item.action == #selector(performMenuAction(_:)) {
            item.state = switch Self.menuActions[item.tag].action {
            case let .triage(status): state { $0.listedTriage == status }
            case let .priority(priority?): state { $0.priority == priority }
            case let .sendToBot(request, _): state { $0.state.sentAt(request) != nil }
            default: .off
            }
            switch Self.menuActions[item.tag].action {
            case let .sendToBot(request, _): item.isEnabled = targets.contains { model.canSend(request, for: $0.item) }
            case .openSession: item.isEnabled = targets.contains { $0.board?.sessionLinks.isEmpty == false }
            case .openInZed:
                item.isHidden = targets.isEmpty || ReadingWorktree.setting.isEmpty
                item.isEnabled = model.canOpenInZed(targets.map(\.item))
            case .openLinked: item.isEnabled = targets.contains { model.linkedPR(of: $0.item) != nil }
            default: break
            }
        }
    }

    @objc private func performMenuAction(_ sender: NSMenuItem) {
        let ids = targets().map(\.item.id)
        guard !ids.isEmpty else { return }
        model.perform(Self.menuActions[sender.tag].action, on: ids)
    }

    private static func area(tagged tag: Int) -> Area? {
        Area.allCases.indices.contains(tag) ? Area.allCases[tag] : nil
    }

    /// As the priorities: an area all of them have already is cleared; No Area clears any.
    @objc private func performAreaAction(_ sender: NSMenuItem) {
        let ids = targets().map(\.item.id)
        guard !ids.isEmpty else { return }
        model.perform(.area(Self.area(tagged: sender.tag)), on: ids)
    }

    @objc private func requestReviewOfLogin(_ sender: NSMenuItem) {
        guard let login = sender.representedObject as? String else { return }
        let ids = targets().map(\.item.id)
        guard !ids.isEmpty else { return }
        model.perform(.requestReview(login), on: ids)
    }

    /// Asks for a login (`AppModel.reviewerPrompt`), who then joins the people offered.
    @objc private func requestReviewOfOther() {
        let ids = targets().map(\.item.id)
        guard !ids.isEmpty else { return }
        model.perform(.askReviewer, on: ids)
    }

    @objc private func toggleClickedDrafts() {
        let ids = targets().map(\.item.id)
        guard !ids.isEmpty else { return }
        model.perform(.toggleDraft, on: ids)
    }

    @objc private func copyClickedLinks() {
        let ids = targets().map(\.item.id)
        guard !ids.isEmpty else { return }
        model.perform(.copyLink, on: ids)
    }
}

/// The whole menu of the item shown, out of a button (`ItemContextMenu`).
struct ItemMenuButton<Label: View>: View {
    @Environment(AppModel.self) private var model
    @ViewBuilder let label: Label
    @State private var anchor = Anchor()

    var body: some View {
        Button {
            let menu = anchor.menu ?? ItemContextMenu(model: model) { [model] in
                model.selectedItem.map { [model.row(for: $0)] } ?? []
            }
            anchor.menu = menu
            // The menu holds up whoever opens it until it is closed, which would be the button.
            Task {
                guard let view = anchor.view else { return }
                menu.menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
            }
        } label: {
            label
        }
        .background(AnchorView(anchor: anchor))
    }

    @MainActor
    fileprivate final class Anchor {
        weak var view: NSView?
        var menu: ItemContextMenu?
    }

    private struct AnchorView: NSViewRepresentable {
        let anchor: Anchor

        func makeNSView(context _: Context) -> NSView {
            let view = NSView()
            anchor.view = view
            return view
        }

        func updateNSView(_ view: NSView, context _: Context) { anchor.view = view }
    }
}
