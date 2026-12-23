import AppKit
import SwiftUI

/// The dense, sectioned item list, backed by `NSTableView`.
struct ItemTableView: NSViewRepresentable {
    var rows: [TableRow]
    /// Shows the Parity tab's columns rather than the others'.
    var isParity: Bool
    var viewer: String?
    @Binding var selection: TableSelection?
    var sort: ItemSort
    var focusRequest: Int
    var badges: (String) -> [Badge]
    var contribution: (String) -> Contribution?
    /// The affiliation submenu for the authors of the right-clicked rows.
    var affiliationMenu: ([String]) -> NSMenu
    /// Whether an item has a PR at the other end of a parity pair (Go to Linked PR).
    var hasLinkedPR: (Item) -> Bool
    /// Whether a request to a Grok Bot applies to an item.
    var canSendToBot: (BotRequest, Item) -> Bool
    /// The people offered under Request Review (`AppModel.reviewers`), read as the menu opens.
    var reviewers: () -> [String]
    /// Changes when badge data or avatars change, which the rows themselves don't reflect.
    var badgeVersion: Int
    /// An action on the selected items (or the right-clicked one, if it is outside the selection).
    var onAction: (ItemAction, [Item.ID]) -> Void
    var onSort: (ItemSort) -> Void
    var onToggleSection: (ListSection) -> Void
    var onFocusFilter: () -> Void
    var onFocusComposer: () -> Void
    /// Clears the list filter; false if there was none.
    var onClearFilter: () -> Bool
    /// Every selected row, told before `selection` (the one the detail shows) moves.
    var onSelectRows: (Set<TableSelection>) -> Void
    /// Selection made by the table itself (e.g. moving to a neighbor when the selected row goes
    /// away); unlike user selection it must not count as opening the item.
    var onAutoSelect: (TableSelection?) -> Void
    /// A GitHub link pasted (⌘V) or dropped on the list.
    var onOpenLink: (ItemLink) -> Void
    /// ⌥↑ / ⌥↓: the PR before or after the selected one along its stack (-1 toward the base).
    var onStepInStack: (Int) -> Bool
    /// Undo for list actions, answering ⌘Z while the table has focus.
    var listUndoManager: UndoManager
    /// Out of sight under the focus. AppKit's own hiding: made transparent by SwiftUI, the table
    /// went on following the pointer, and its tooltips came up over the diff.
    var isHidden = false

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let table = ItemNSTableView()
        table.style = .plain
        table.rowHeight = 20
        table.intercellSpacing = NSSize(width: 6, height: 0)
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.floatsGroupRows = true
        table.usesAlternatingRowBackgroundColors = true
        // The title column is sized manually to fill whatever the other columns leave.
        table.columnAutoresizingStyle = .noColumnAutoresizing
        for column in ItemColumn.allCases {
            table.addTableColumn(column.makeTableColumn())
        }
        table.autosaveName = "ItemTable"
        table.autosaveTableColumns = true
        // A column added after the order was saved comes last; Avatar stands in for Author and
        // Link takes its place in the Parity tab, so they go beside it.
        for (column, offset) in [(ItemColumn.avatar, 0), (.link, 1)] {
            let author = table.column(withIdentifier: ItemColumn.author.identifier)
            let index = table.column(withIdentifier: column.identifier)
            guard author >= 0, index >= 0 else { continue }
            let target = index > author ? author + offset : author + offset - 1
            if index != target { table.moveColumn(index, toColumn: target) }
        }
        // Area, new to a layout saved before it (which puts it last), goes right after the number.
        let area = table.column(withIdentifier: ItemColumn.area.identifier)
        if area == table.numberOfColumns - 1 {
            let number = table.column(withIdentifier: ItemColumn.number.identifier)
            if number >= 0, area > number { table.moveColumn(area, toColumn: number + 1) }
        }
        // The stack rail, new to a layout saved before it (which puts it last), goes left of the number.
        let stack = table.column(withIdentifier: ItemColumn.stack.identifier)
        let number = table.column(withIdentifier: ItemColumn.number.identifier)
        if stack == table.numberOfColumns - 1, number >= 0, stack > number {
            table.moveColumn(stack, toColumn: number)
        }
        // Review was gone for a while; a layout saved then has it last.
        let review = table.column(withIdentifier: ItemColumn.review.identifier)
        let turn = table.column(withIdentifier: ItemColumn.turn.identifier)
        if review >= 0, turn >= 0, review > turn {
            table.moveColumn(review, toColumn: turn)
        }
        table.sortDescriptors = [NSSortDescriptor(key: sort.key.rawValue, ascending: sort.ascending)]

        let coordinator = context.coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        // Rows drag out as links (to a browser, Notes, a chat). Only sideways: a vertical drag
        // still selects a run of rows.
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.verticalMotionCanBeginDrag = false
        table.doubleAction = #selector(Coordinator.openClickedItem)
        table.keyHandler = { [weak coordinator] event in coordinator?.handleKey(event) ?? false }
        table.headerClickHandler = { [weak coordinator] row in coordinator?.toggleHeader(at: row) ?? false }
        table.copyLinksHandler = { [weak coordinator] in coordinator?.copySelectedLinks() ?? false }
        table.openLinkHandler = { [weak coordinator] link in coordinator?.openLink(link) }
        // Links dropped from a browser's address bar or a page open their items.
        table.registerForDraggedTypes([.URL, .string])
        table.toolTipProvider = { [weak coordinator] row, column in coordinator?.toolTip(row: row, column: column) }
        table.listUndoManager = listUndoManager
        table.menu = coordinator.makeContextMenu()
        coordinator.table = table
        coordinator.startClock()

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true

        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            coordinator, selector: #selector(Coordinator.fitTitleColumn),
            name: NSView.frameDidChangeNotification, object: scroll.contentView
        )
        NotificationCenter.default.addObserver(
            coordinator, selector: #selector(Coordinator.fitTitleColumn),
            name: NSTableView.columnDidResizeNotification, object: table
        )
        NotificationCenter.default.addObserver(
            coordinator, selector: #selector(Coordinator.resetColumns),
            name: .resetItemTableColumns, object: nil
        )
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        // First, as only a view in sight takes the keyboard.
        if scroll.isHidden != isHidden {
            scroll.isHidden = isHidden
            context.coordinator.table?.resetToolTip()
        }
        context.coordinator.update(self)
    }

    /// Take whatever space is offered. Without this SwiftUI uses the table's fitting size (the sum
    /// of its column widths) as a minimum, which can force the window wider than the screen.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: NSScrollView, context _: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 600, height: proposal.height ?? 400)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        weak var table: ItemNSTableView?
        private var parent: ItemTableView
        private var rows: [TableRow] = []
        private var viewer: String?
        private var badgeVersion = 0
        private var focusRequest = 0
        /// Which tab's columns show; nil until the first update.
        private var isParity: Bool?
        /// Set while the table is changed programmatically, so callbacks don't write back.
        private var isApplyingUpdate = false
        private var lastSelectedRow = -1
        /// The selection the table last showed, to tell a new one (scrolled to) from the same one
        /// at a new index after rows came or went above it (left where it is).
        private var shownSelection: TableSelection?
        private var clock: Task<Void, Never>?

        init(_ parent: ItemTableView) {
            self.parent = parent
            focusRequest = parent.focusRequest
        }

        func update(_ parent: ItemTableView) {
            self.parent = parent
            guard let table else { return }
            isApplyingUpdate = true
            defer { isApplyingUpdate = false }

            // What is selected, by identity, before rows move around.
            let selected = Set(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].selectionID : nil })

            // The tab's columns first, so rows animating in come with all their cells.
            if isParity != parent.isParity {
                isParity = parent.isParity
                fitTitleColumn()
            }

            if parent.rows != rows || parent.viewer != viewer {
                let old = rows
                let viewerChanged = parent.viewer != viewer
                rows = parent.rows
                viewer = parent.viewer
                badgeVersion = parent.badgeVersion
                table.resetToolTip()
                measureTitles()
                if viewerChanged || !animateChanges(from: old, in: table) {
                    table.reloadData()
                }
                updateTagMode()
            } else if parent.badgeVersion != badgeVersion {
                badgeVersion = parent.badgeVersion
                // The columns that show authors: their avatars and marks, or (Link) an adopted PR's.
                let columns = IndexSet([ItemColumn.author, .avatar, .link].map { table.column(withIdentifier: $0.identifier) }.filter { $0 >= 0 })
                table.reloadData(forRowIndexes: IndexSet(integersIn: 0 ..< rows.count), columnIndexes: columns)
            }

            if let selection = parent.selection {
                if let row = index(of: selection) {
                    // Keep a multiple selection the primary item belongs to; otherwise select it alone.
                    let others = selected.contains(selection) ? selected.compactMap(index(of:)) : []
                    select(row, alongWith: others, scroll: selection != shownSelection)
                } else if isCollapsed(selection.section) {
                    // Only hidden in a collapsed section: the item stays selected (and in the
                    // detail pane), and is highlighted again where it was once the section opens.
                    if table.selectedRow != -1 { table.deselectAll(nil) }
                } else if let replacement = nearestItemRow(to: lastSelectedRow) {
                    // The selected item is gone, or not in the list now asked for: select its neighbor.
                    select(replacement, scroll: true)
                    let id = rows[replacement].selectionID
                    DispatchQueue.main.async { self.parent.onAutoSelect(id) }
                } else {
                    table.deselectAll(nil)
                    shownSelection = nil
                }
            } else {
                if table.selectedRow != -1 { table.deselectAll(nil) }
                shownSelection = nil
            }

            if parent.focusRequest != focusRequest {
                focusRequest = parent.focusRequest
                // Under the focus the list isn't seen, and the keyboard stays with the detail.
                if !DetailFocus.shared.isOn { table.window?.makeFirstResponder(table) }
            }
        }

        private func index(of selection: TableSelection) -> Int? {
            rows.firstIndex { $0.selectionID == selection }
        }

        /// Selects `row`, scrolling to it only when asked: a selection that just moved because
        /// rows came or went above it (a section toggled) stays where the user scrolled.
        private func select(_ row: Int, alongWith others: [Int] = [], scroll: Bool) {
            guard let table else { return }
            lastSelectedRow = row
            shownSelection = rows[row].selectionID
            let indexes = IndexSet(others).union([row])
            if table.selectedRowIndexes != indexes {
                table.selectRowIndexes(indexes, byExtendingSelection: false)
            }
            if scroll { table.scrollRowToVisible(row) }
        }

        /// Moves, inserts and removes rows with animation instead of reloading, so an item given a
        /// new Status travels to its new section, one leaving the list fades out, and a section
        /// expands or collapses the same way whatever its size. Returns false when rows can't be
        /// matched up (duplicate identities), for the caller to reload.
        private func animateChanges(from old: [TableRow], in table: NSTableView) -> Bool {
            let oldKeys = old.map(\.animationKey)
            let newKeys = rows.map(\.animationKey)
            let oldSet = Set(oldKeys)
            let newSet = Set(newKeys)
            guard oldSet.count == oldKeys.count, newSet.count == newKeys.count else { return false }
            let removed = IndexSet(oldKeys.indices.filter { !newSet.contains(oldKeys[$0]) })

            // Changes in an update block apply one after another, each to the rows as the previous
            // one left them; `current` follows along.
            var current = oldKeys.indices.filter { !removed.contains($0) }.map { oldKeys[$0] }
            table.beginUpdates()
            table.removeRows(at: removed, withAnimation: [.effectFade, .slideUp])
            for (target, key) in newKeys.enumerated() {
                if current.indices.contains(target), current[target] == key { continue }
                // Everything before `target` already matches, so a row still to place sits after it.
                if let source = current[target...].firstIndex(of: key) {
                    table.moveRow(at: source, to: target)
                    current.insert(current.remove(at: source), at: target)
                } else {
                    table.insertRows(at: [target], withAnimation: [.effectFade, .slideDown])
                    current.insert(key, at: target)
                }
            }
            table.endUpdates()

            // Rows that stayed or moved may show something new: a header's count, an item's
            // section, Turn or priority tint.
            let oldRows = Dictionary(uniqueKeysWithValues: zip(oldKeys, old))
            let changed = IndexSet(rows.indices.filter { index in oldRows[newKeys[index]].map { $0 != rows[index] } ?? false })
            if !changed.isEmpty {
                table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integersIn: 0 ..< table.numberOfColumns))
                for row in changed {
                    if let view = table.rowView(atRow: row, makeIfNecessary: false) as? ItemRowView { configure(view, for: row) }
                }
            }
            return true
        }

        private func isCollapsed(_ section: ListSection) -> Bool {
            rows.contains { if case .header(section, _, true, _) = $0 { true } else { false } }
        }

        private func nearestItemRow(to index: Int) -> Int? {
            guard index >= 0, !rows.isEmpty else { return nil }
            let start = min(index, rows.count - 1)
            return (start ..< rows.count).first { rows[$0].selectionID != nil }
                ?? (0 ..< start).reversed().first { rows[$0].selectionID != nil }
        }

        /// Selected items, top to bottom, each once even if it shows in several sections.
        private var selectedItemIDs: [Item.ID] {
            guard let table else { return [] }
            return unique(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].selectionID?.itemID : nil })
        }

        private func unique(_ ids: [Item.ID]) -> [Item.ID] {
            var seen = Set<Item.ID>()
            return ids.filter { seen.insert($0).inserted }
        }

        // MARK: Keyboard

        func handleKey(_ event: NSEvent) -> Bool {
            guard event.modifierFlags.intersection([.command, .control]).isEmpty,
                  let key = event.charactersIgnoringModifiers
            else { return false }
            if DetailFocus.shared.isOn, !event.modifierFlags.contains(.option),
               DetailFocus.shared.keyHandler?(key) == true { return true }
            // ⌥ with a Grok Bot key opens the send sheet to add a note.
            if event.modifierFlags.contains(.option) {
                let up = String(UnicodeScalar(NSUpArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
                if key == up || key == down {
                    // Otherwise the key goes on, e.g. to scroll the conversation.
                    return parent.onStepInStack(key == up ? -1 : 1)
                }
                let request: BotRequest? = switch key {
                case "e": .investigate
                case "f": .track
                case "d": .adopt
                case "r": .merge
                default: nil
                }
                guard let request else { return false }
                let ids = selectedItemIDs
                if !ids.isEmpty { parent.onAction(.sendToBot(request, withNote: true), ids) }
                return true
            }
            switch key {
            case "\u{1b}":
                // Escape clears the selection, returning the detail pane to its empty state; with
                // nothing selected it clears the filter.
                guard let table else { return false }
                if table.selectedRow != -1 {
                    table.deselectAll(nil)
                } else if !parent.onClearFilter() {
                    return false
                }
            // With ⇧ too, for the focus, where j and k alone go from file to file.
            case "j", "J": move(by: 1)
            case "k", "K": move(by: -1)
            case "/": parent.onFocusFilter()
            case "c": parent.onFocusComposer()
            default:
                let action: ItemAction? = switch key {
                case "w": .triage(.working)
                case "b": .triage(.backlog)
                case "s": .triage(.skipped)
                case "m": .triage(.muted)
                case "1": .priority(.high)
                case "2": .priority(.medium)
                case "3": .priority(.low)
                case "0": .priority(nil)
                case "p": .togglePin
                case "n": .toggleRead
                case "a": .addToDesk
                case "o", "\r": .openInBrowser
                case "u": .openAuthorProfile
                // 👀 / 🔥 / 🫴 go only with ⌥, by the send panel: a message sent can't be taken
                // back, which a stray key shouldn't do. 🚀 always asks first.
                case "r": .sendToBot(.merge)
                case "t": .openSession
                case "l": .openLinked
                default: nil
                }
                guard let action else { return false }
                let ids = selectedItemIDs
                if !ids.isEmpty { parent.onAction(action, ids) }
            }
            return true
        }

        private func move(by delta: Int) {
            guard let table else { return }
            var row = table.selectedRow
            repeat {
                row += delta
            } while rows.indices.contains(row) && rows[row].selectionID == nil
            guard rows.indices.contains(row) else { return }
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }

        // MARK: Layout

        /// Shows the columns of the current tab and gives the title column all width the others
        /// leave, letting columns give way (`ItemColumn.givesWay`) while it would be narrower than
        /// `ItemColumn.titleRoom`.
        @objc func fitTitleColumn() {
            guard let table, let isParity,
                  let clip = table.enclosingScrollView?.contentView,
                  let title = table.tableColumn(withIdentifier: ItemColumn.title.identifier)
            else { return }
            func shown(_ column: ItemColumn, givingWay: Int) -> Bool {
                if ItemColumn.parityOnly.contains(column) { return isParity }
                if ItemColumn.notInParity.contains(column), isParity { return false }
                let given = ItemColumn.givesWay.prefix(givingWay)
                return column == .avatar ? given.contains(.author) : !given.contains(column)
            }
            let columns = table.tableColumns.compactMap { tableColumn in
                ItemColumn(rawValue: tableColumn.identifier.rawValue).map { ($0, tableColumn) }
            }
            func titleWidth(givingWay: Int) -> CGFloat {
                let others = columns.reduce(0) { sum, pair in
                    pair.0 == .title || !shown(pair.0, givingWay: givingWay) ? sum : sum + pair.1.width
                }
                let spacing = table.intercellSpacing.width * CGFloat(table.tableColumns.count)
                return floor(clip.bounds.width - others - spacing)
            }
            var givingWay = 0
            while givingWay < ItemColumn.givesWay.count, titleWidth(givingWay: givingWay) < ItemColumn.titleRoom {
                givingWay += 1
            }
            for (column, tableColumn) in columns where column != .title {
                let hidden = !shown(column, givingWay: givingWay)
                if tableColumn.isHidden != hidden { tableColumn.isHidden = hidden }
            }
            let target = max(title.minWidth, titleWidth(givingWay: givingWay))
            // Setting the width posts columnDidResize again, which then finds nothing to change.
            if abs(title.width - target) >= 1 {
                title.width = target
            }
            // Once columns give way, the title cells lay out as if no wider than `titleRoom`: the
            // width a column leaves would otherwise bring back what the cells just shortened
            // (tags, the latest event), only to shorten it again as the list narrows on.
            let slack = givingWay > 0 ? max(0, floor(target - ItemColumn.titleRoom)) : 0
            titleLayoutWidth = target - slack
            if slack != titleSlack {
                titleSlack = slack
                let column = table.column(withIdentifier: ItemColumn.title.identifier)
                let visible = table.rows(in: table.visibleRect)
                for row in visible.lowerBound ..< visible.upperBound {
                    (table.view(atColumn: column, row: row, makeIfNecessary: false) as? RunsCellView)?.reservedWidth = slack
                }
            }
            updateTagMode()
        }

        /// See `fitTitleColumn`.
        private var titleSlack: CGFloat = 0
        /// The width title cells lay out in: the title column's, less `titleSlack`.
        private var titleLayoutWidth: CGFloat = .infinity
        /// What each item row's title cell needs with its tags in full; nil for headers.
        private var fullTitleWidths: [CGFloat?] = []
        /// Whether every title's tags are shortened: on while more than a quarter of the rows
        /// would be cut short with them in full. One mode for all rows, so a tag reads the same in
        /// every row, and it only turns on as the list narrows.
        private var abbreviatesTags = false

        private func measureTitles() {
            fullTitleWidths = rows.map { row in
                guard case let .item(_, itemRow) = row else { return nil }
                let runs = ItemColumn.title.runs(for: itemRow, viewer: viewer, badges: parent.badges, contribution: parent.contribution, now: Date())
                return RunsCellView.requiredWidth(runs)
            }
        }

        private func updateTagMode() {
            guard let table else { return }
            let widths = fullTitleWidths.compactMap(\.self)
            let cut = widths.count { $0 > titleLayoutWidth + 0.5 }
            let abbreviates = cut * 4 > widths.count
            guard abbreviates != abbreviatesTags else { return }
            abbreviatesTags = abbreviates
            let column = table.column(withIdentifier: ItemColumn.title.identifier)
            guard column >= 0, !rows.isEmpty else { return }
            table.reloadData(forRowIndexes: IndexSet(integersIn: 0 ..< rows.count), columnIndexes: [column])
        }

        /// Puts the columns back in their first order and widths; the table saves them as usual.
        @objc func resetColumns() {
            guard let table else { return }
            for (target, column) in ItemColumn.allCases.enumerated() {
                let index = table.column(withIdentifier: column.identifier)
                guard index >= 0 else { continue }
                if index != target { table.moveColumn(index, toColumn: target) }
                if column != .title { table.tableColumns[target].width = column.width }
            }
            fitTitleColumn()
        }

        /// Keeps the relative times fresh between syncs.
        func startClock() {
            clock = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    guard let self, let table else { return }
                    let visible = table.rows(in: table.visibleRect)
                    let columns = IndexSet([ItemColumn.title, .age, .updated].map { table.column(withIdentifier: $0.identifier) })
                    table.reloadData(forRowIndexes: IndexSet(integersIn: visible.lowerBound ..< visible.upperBound), columnIndexes: columns)
                }
            }
        }

        @objc func openClickedItem() {
            guard let table, rows.indices.contains(table.clickedRow),
                  let id = rows[table.clickedRow].selectionID?.itemID
            else { return }
            parent.onAction(.openInBrowser, [id])
        }

        // MARK: Context menu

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
        /// (`ItemMenu`), laid out in `makeContextMenu`: where else the item is; what I make of it
        /// (read, pin, then Status, Priority and Area as submenus); the PR on GitHub (draft or ready,
        /// Request Review); what it is tied to (its linked PR, its author); the bots.
        private static let menuActions: [MenuAction] = [
            MenuAction(title: "Open on GitHub", action: .openInBrowser, symbol: "arrow.up.right", key: "o"),
            MenuAction(title: "Open Agent Session", action: .openSession, symbol: "terminal", key: "t"),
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
        private static let placeActions = 0 ..< 2
        private static let markActions = 2 ..< 4
        private static let statusActions = 4 ..< 8
        private static let priorityActions = 8 ..< 12
        private static let relatedActions = 12 ..< 14
        private static let botActions = 14 ..< menuActions.count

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
            for login in parent.reviewers() {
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

        func makeContextMenu() -> NSMenu {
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

        /// Rows a context-menu command applies to: the whole selection when the right-clicked row is
        /// part of it, as in Finder, otherwise just that row.
        private var menuTargets: [ItemRow] {
            guard let table, rows.indices.contains(table.clickedRow), rows[table.clickedRow].selectionID != nil else { return [] }
            let indexes = table.selectedRowIndexes.contains(table.clickedRow) ? Array(table.selectedRowIndexes) : [table.clickedRow]
            var seen = Set<Item.ID>()
            return indexes.compactMap { index in
                guard rows.indices.contains(index), case let .item(_, row) = rows[index], seen.insert(row.item.id).inserted else { return nil }
                return row
            }
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            let targets = menuTargets
            for item in menu.items { item.isHidden = targets.isEmpty }
            let authors = targets.compactMap(\.item.author)
            affiliationItem.isHidden = authors.isEmpty
            if !authors.isEmpty { affiliationItem.submenu = parent.affiliationMenu(authors) }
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
                case let .sendToBot(request, _): item.isEnabled = targets.contains { parent.canSendToBot(request, $0.item) }
                case .openSession: item.isEnabled = targets.contains { $0.board?.sessionLinks.isEmpty == false }
                case .openLinked: item.isEnabled = targets.contains { parent.hasLinkedPR($0.item) }
                default: break
                }
            }
        }

        @objc private func performMenuAction(_ sender: NSMenuItem) {
            let ids = menuTargets.map(\.item.id)
            guard !ids.isEmpty else { return }
            parent.onAction(Self.menuActions[sender.tag].action, ids)
        }

        private static func area(tagged tag: Int) -> Area? {
            Area.allCases.indices.contains(tag) ? Area.allCases[tag] : nil
        }

        /// As the priorities: an area all of them have already is cleared; No Area clears any.
        @objc private func performAreaAction(_ sender: NSMenuItem) {
            let ids = menuTargets.map(\.item.id)
            guard !ids.isEmpty else { return }
            parent.onAction(.area(Self.area(tagged: sender.tag)), ids)
        }

        @objc private func requestReviewOfLogin(_ sender: NSMenuItem) {
            guard let login = sender.representedObject as? String else { return }
            let ids = menuTargets.map(\.item.id)
            guard !ids.isEmpty else { return }
            parent.onAction(.requestReview(login), ids)
        }

        /// Asks for a login (`AppModel.reviewerPrompt`), who then joins the people offered.
        @objc private func requestReviewOfOther() {
            let ids = menuTargets.map(\.item.id)
            guard !ids.isEmpty else { return }
            parent.onAction(.askReviewer, ids)
        }

        @objc private func toggleClickedDrafts() {
            let ids = menuTargets.map(\.item.id)
            guard !ids.isEmpty else { return }
            parent.onAction(.toggleDraft, ids)
        }

        @objc private func copyClickedLinks() {
            let ids = menuTargets.map(\.item.id)
            guard !ids.isEmpty else { return }
            parent.onAction(.copyLink, ids)
        }

        /// Edit > Copy Link while the table has focus: every selected item, not just the primary one.
        func copySelectedLinks() -> Bool {
            let ids = selectedItemIDs
            guard !ids.isEmpty else { return false }
            parent.onAction(.copyLink, ids)
            return true
        }

        // MARK: NSTableViewDataSource

        func numberOfRows(in _: NSTableView) -> Int {
            rows.count
        }

        func tableView(_: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard rows.indices.contains(row), case let .item(_, itemRow) = rows[row] else { return nil }
            let item = NSPasteboardItem()
            item.setString(itemRow.item.url, forType: .URL)
            item.setString(itemRow.item.url, forType: .string)
            // The link's title where the destination shows one, as Safari's links carry.
            item.setString("#\(itemRow.item.number) \(itemRow.item.title)", forType: NSPasteboard.PasteboardType("public.url-name"))
            return item
        }

        func openLink(_ link: ItemLink) {
            parent.onOpenLink(link)
        }

        /// Accepts a link to an item (`ItemLink`) dropped anywhere on the list, but not its own rows.
        func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow _: Int, proposedDropOperation _: NSTableView.DropOperation) -> NSDragOperation {
            guard info.draggingSource as? NSTableView !== tableView, ItemNSTableView.link(on: info.draggingPasteboard) != nil else { return [] }
            tableView.setDropRow(-1, dropOperation: .on)
            return .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row _: Int, dropOperation _: NSTableView.DropOperation) -> Bool {
            guard info.draggingSource as? NSTableView !== tableView, let link = ItemNSTableView.link(on: info.draggingPasteboard) else { return false }
            parent.onOpenLink(link)
            return true
        }

        // MARK: NSTableViewDelegate

        func tableView(_: NSTableView, isGroupRow row: Int) -> Bool {
            if case .header = rows[row] { true } else { false }
        }

        func tableView(_: NSTableView, heightOfRow row: Int) -> CGFloat {
            if case .header = rows[row] { 24 } else { 20 }
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            switch rows[row] {
            case let .header(section, count, collapsed, inParity):
                let cell = reusableCell(tableView, id: "header")
                cell.alignment = .leading
                cell.runs = [
                    .symbol(collapsed ? "chevron.right" : "chevron.down", color: .secondaryLabelColor),
                    .text(section.title, font: CellFont.smallBold),
                    .text(String(count), color: .secondaryLabelColor, font: CellFont.digits),
                ] + (inParity == 0 ? [] : [.text("(+\(inParity) in Parity)", color: .tertiaryLabelColor, font: CellFont.small)])
                cell.opacity = 1
                return cell

            case let .item(_, itemRow):
                guard let tableColumn, let column = ItemColumn(rawValue: tableColumn.identifier.rawValue) else { return nil }
                let cell = reusableCell(tableView, id: column.rawValue)
                cell.alignment = column.alignment
                cell.runs = column.runs(
                    for: itemRow, viewer: viewer, badges: parent.badges, contribution: parent.contribution, now: Date(),
                    abbreviatesTags: column == .title && abbreviatesTags
                )
                cell.opacity = Self.opacity(of: itemRow.item, in: column)
                cell.reservedWidth = column == .title ? titleSlack : 0
                return cell
            }
        }

        /// Closed items fade, and drafts nearly as much (all but the unread dot, which still has
        /// to catch the eye), so the PRs ready for review stand out.
        private static func opacity(of item: Item, in column: ItemColumn) -> CGFloat {
            // The unread dot still has to catch the eye, and a rail fading in some rows would
            // look broken.
            if column == .stack { return 1 }
            if !item.isOpen { return 0.55 }
            if item.isDraft { return 0.6 }
            return 1
        }

        /// The tooltip for a cell, worked out only when it is about to show; see
        /// `ItemNSTableView.toolTipProvider`.
        func toolTip(row: Int, column: Int) -> String? {
            guard let table, rows.indices.contains(row) else { return nil }
            switch rows[row] {
            case let .header(section, _, _, inParity):
                guard inParity > 0 else { return section.help }
                return "\(section.help)\n\n+\(inParity): parity PRs promoted upstream that would be here, listed in the Parity tab's Upstream section instead (⌘2)."
            case let .item(_, itemRow):
                guard table.tableColumns.indices.contains(column),
                      let itemColumn = ItemColumn(rawValue: table.tableColumns[column].identifier.rawValue)
                else { return nil }
                switch itemColumn {
                case .title:
                    var truncated = (table.view(atColumn: column, row: row, makeIfNecessary: false) as? RunsCellView)?.truncatedText
                    // With its tags shortened, the title shows in full, in place of the cut one.
                    if abbreviatesTags, let shortened = ItemColumn.shortenedTitle(itemRow.item.title) {
                        let others = (truncated ?? "").split(separator: "\n").map(String.init).filter { $0 != shortened }
                        truncated = ([itemRow.item.title] + others).joined(separator: "\n")
                    }
                    let links = itemRow.board?.sessionLinks ?? []
                    let sessions = AgentSession.summary(of: links).map { "\($0) (t to open\(links.count > 1 ? " the latest" : ""))" }
                    let adoption = itemRow.adoption.map { adoption in
                        "Adopted by the parity agent in \(adoption.staging.repo)#\(adoption.staging.number): \(adoption.stage) (l to go there)"
                    }
                    let lines = [truncated, sessions, adoption].compactMap(\.self)
                    return lines.isEmpty ? nil : lines.joined(separator: "\n")
                case .author, .avatar: return authorTooltip(itemRow.item.author)
                case .link:
                    return itemRow.paired.map { paired in
                        let line = Self.linkTooltip(paired)
                        // An adopted PR's own row: Link stands in for its author.
                        guard paired.isParityStaging, let author = Parity.outsideAuthor(of: itemRow, viewer: viewer) else { return line }
                        return "\(line)\nAdopted from @\(author)"
                    }
                case .stack: return Self.stackTooltip(itemRow)
                case .area: return itemRow.area?.name
                case .review: return ItemColumn.reviewTooltip(itemRow)
                case .ci: return ItemColumn.ciTooltip(itemRow.item)
                case .size: return itemRow.size?.help
                default: return nil
                }
            }
        }

        /// The PR at the other end of a parity row; an adopted PR names its author, who isn't the
        /// agent or the viewer.
        private static func linkTooltip(_ paired: Item) -> String {
            let line = "\(paired.repo)#\(paired.number) \(paired.title)"
            guard paired.isUpstream, !paired.isParityUpstream, let author = paired.author else { return line }
            return "Adopts \(line)\nby @\(author)"
        }

        private static func stackTooltip(_ row: ItemRow) -> String? {
            guard let rail = row.rail else { return nil }
            let item = row.item
            var lines: [String] = []
            if let number = item.stackNumber, let position = item.stackPosition {
                lines.append("Stack \(number), position \(position)")
                if let base = item.baseRef { lines.append("Base: \(base)") }
            } else if let base = item.baseRef {
                lines.append("Based on \(base)")
            }
            if let number = rail.onCommitsOf { lines.append("On the commits of #\(number)") }
            if let below = rail.belowElsewhere { lines.append("Based on #\(below), in another group") }
            if !rail.aboveElsewhere.isEmpty {
                lines.append(rail.aboveElsewhere.map { "#\($0)" }.joined(separator: ", ") + " on top, in another group")
            }
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }

        private func authorTooltip(_ author: String?) -> String? {
            guard let author else { return nil }
            return ([author] + personFacts(contribution: parent.contribution(author), badges: parent.badges(author)))
                .joined(separator: "\n")
        }

        private func reusableCell(_ tableView: NSTableView, id: String) -> RunsCellView {
            let identifier = NSUserInterfaceItemIdentifier(id)
            if let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? RunsCellView { return cell }
            let cell = RunsCellView()
            cell.identifier = identifier
            return cell
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let view = tableView.makeView(withIdentifier: ItemRowView.identifier, owner: nil) as? ItemRowView ?? {
                let view = ItemRowView()
                view.identifier = ItemRowView.identifier
                // Cells draw into the row's layer rather than one backing store each, so a row
                // scrolling in is one layer to fill, not a dozen.
                view.canDrawSubviewsIntoLayer = true
                return view
            }()
            configure(view, for: row)
            return view
        }

        private func configure(_ view: ItemRowView, for row: Int) {
            switch rows[row] {
            case let .item(_, itemRow):
                view.tint = itemRow.priority?.rowTint
                view.stripe = itemRow.priority?.stripe
                view.drawsSeparator = false
            case .header:
                view.tint = nil
                view.stripe = nil
                // Divides each section from the one above.
                view.drawsSeparator = row > 0
            }
        }

        /// Toggles the section if `row` is a header; see `ItemNSTableView.mouseDown`.
        func toggleHeader(at row: Int) -> Bool {
            guard rows.indices.contains(row), case let .header(section, _, _, _) = rows[row] else { return false }
            parent.onToggleSection(section)
            return true
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            guard case let .header(section, _, _, _) = rows[row] else { return true }
            // A click on the header floating at the top lands here (one in place is taken by
            // `ItemNSTableView.mouseDown`); keyboard navigation just skips over headers. The table
            // also asks about headers it never clicked, such as those around a Shift-click range,
            // so only a plain click on the floating header toggles its section.
            if let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseUp,
               event.modifierFlags.intersection([.shift, .command]).isEmpty,
               row == floatingHeaderRow(in: tableView)
            {
                DispatchQueue.main.async { self.parent.onToggleSection(section) }
            }
            return false
        }

        /// The header floating at the top: that of the section the topmost visible row is in.
        private func floatingHeaderRow(in table: NSTableView) -> Int? {
            let top = table.rows(in: table.visibleRect).location
            guard rows.indices.contains(top) else { return nil }
            return rows[...top].lastIndex { if case .header = $0 { true } else { false } }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isApplyingUpdate, let table = notification.object as? NSTableView else { return }
            let row = table.selectedRow
            if row >= 0 { lastSelectedRow = row }
            shownSelection = rows.indices.contains(row) ? rows[row].selectionID : nil
            parent.onSelectRows(Set(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].selectionID : nil }))
            parent.selection = shownSelection
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange _: [NSSortDescriptor]) {
            guard let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key.flatMap(ItemSort.Key.init(rawValue:))
            else { return }
            parent.onSort(ItemSort(key: key, ascending: descriptor.ascending))
        }
    }
}

private extension TableRow {
    /// Identity across updates, for animating them. An item in the triage sections keeps one
    /// identity whatever its section, so a new Status moves it; Recently viewed, Pinned and the
    /// Inbox show copies, which keep their own.
    enum AnimationKey: Hashable {
        case header(ListSection)
        case item(ListSection?, Item.ID)
    }

    var animationKey: AnimationKey {
        switch self {
        case let .header(section, _, _, _): .header(section)
        case let .item(section, row): .item([.recent, .pinned, .inbox].contains(section) ? section : nil, row.item.id)
        }
    }
}

/// Routes single-key shortcuts to the coordinator before normal table handling, and ⌘Z to the
/// list's own undo.
final class ItemNSTableView: NSTableView {
    var keyHandler: ((NSEvent) -> Bool)?
    /// Returns whether the row was a section header and was toggled.
    var headerClickHandler: ((Int) -> Bool)?
    weak var listUndoManager: UndoManager?
    /// Copies the selected items' links; returns whether anything was selected.
    var copyLinksHandler: (() -> Bool)?
    /// The tooltip for the cell at a row and column.
    var toolTipProvider: ((Int, Int) -> String?)?
    /// Opens a link pasted or dropped on the list.
    var openLinkHandler: ((ItemLink) -> Void)?

    @objc func undo(_: Any?) { listUndoManager?.undo() }
    @objc func redo(_: Any?) { listUndoManager?.redo() }

    /// Sent by Edit > Copy Link down the responder chain; see `PRDeskApp`.
    @objc func copyItemLinks(_: Any?) {
        if copyLinksHandler?() != true { NSSound.beep() }
    }

    /// Edit > Copy (⌘C) in the list copies the selected items' links too.
    @objc func copy(_ sender: Any?) {
        copyItemLinks(sender)
    }

    /// Edit > Paste (⌘V) in the list opens the item a copied link names.
    @objc func paste(_: Any?) {
        guard let link = Self.link(on: .general) else { return NSSound.beep() }
        openLinkHandler?(link)
    }

    /// The issue or PR a pasteboard's link (or `#n` text) names, if the app shows its repository.
    static func link(on pasteboard: NSPasteboard) -> ItemLink? {
        let text = (pasteboard.readObjects(forClasses: [NSURL.self], options: nil)?.first as? URL)?.absoluteString
            ?? pasteboard.string(forType: .string)
        return text.flatMap { ItemLink($0) }
    }

    /// The list of a window, for ⌘V and the list's keys while the focus is elsewhere in it.
    static func list(in window: NSWindow?) -> ItemNSTableView? {
        window?.contentView?.firstDescendant(of: ItemNSTableView.self)
    }

    /// Whether ⌘V in a window would open a link in its list.
    static func canPaste(in window: NSWindow?) -> Bool {
        link(on: .general) != nil && list(in: window) != nil
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        guard let manager = listUndoManager else { return super.validateUserInterfaceItem(item) }
        switch item.action {
        case #selector(undo(_:)):
            (item as? NSMenuItem)?.title = manager.undoMenuItemTitle
            return manager.canUndo
        case #selector(redo(_:)):
            (item as? NSMenuItem)?.title = manager.redoMenuItemTitle
            return manager.canRedo
        case #selector(copy(_:)):
            return selectedRow != -1
        case #selector(paste(_:)):
            return Self.link(on: .general) != nil
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) == true { return }
        super.keyDown(with: event)
    }

    // MARK: Tooltips

    // One tooltip area, over the cell under the mouse, instead of one per cell: cells don't
    // work out tooltips while being set up, and scrolling has no tooltip areas to move.
    private var toolTipCell: (row: Int, column: Int)?
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateToolTipCell(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        resetToolTip()
    }

    /// Forgets the hovered cell, e.g. after rows changed under it.
    func resetToolTip() {
        guard toolTipCell != nil else { return }
        toolTipCell = nil
        removeAllToolTips()
    }

    private func updateToolTipCell(at point: NSPoint) {
        let row = row(at: point)
        let column = column(at: point)
        guard row >= 0, column >= 0 else { return resetToolTip() }
        if let toolTipCell, toolTipCell == (row, column) { return }
        removeAllToolTips()
        toolTipCell = (row, column)
        // A header spans the whole row.
        let rect = delegate?.tableView?(self, isGroupRow: row) == true ? rect(ofRow: row) : frameOfCell(atColumn: column, row: row)
        addToolTip(rect, owner: self, userData: nil)
    }

    override func mouseDown(with event: NSEvent) {
        // The table never asks whether to select a header sitting in place, so `shouldSelectRow`
        // only sees clicks on the floating one; take the others here.
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, headerClickHandler?(row) == true { return }
        super.mouseDown(with: event)
    }
}

extension ItemNSTableView: NSViewToolTipOwner {
    nonisolated func view(_: NSView, stringForToolTip _: NSView.ToolTipTag, point _: NSPoint, userData _: UnsafeMutableRawPointer?) -> String {
        MainActor.assumeIsolated {
            guard let toolTipCell else { return "" }
            return toolTipProvider?(toolTipCell.row, toolTipCell.column) ?? ""
        }
    }
}

/// A row view that tints unselected rows, e.g. by priority, and marks selected ones with a bar.
final class ItemRowView: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("itemRow")

    var tint: NSColor? {
        didSet { needsDisplay = true }
    }

    /// The bar at the leading edge of the row while selected, whose ground hides `tint`.
    var stripe: NSColor? {
        didSet { if stripe != oldValue { needsDisplay = true } }
    }

    /// A hairline along the top, for section headers.
    var drawsSeparator = false {
        didSet { needsDisplay = true }
    }

    /// No crossfade of the alternating stripe when a row slides to the other parity: the cells
    /// draw into the row's layer, so each frame of the fade would redraw the whole row.
    override class func defaultAnimation(forKey key: NSAnimatablePropertyKey) -> Any? {
        key == "backgroundColor" ? nil : super.defaultAnimation(forKey: key)
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if drawsSeparator {
            NSColor.separatorColor.setFill()
            NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 1 / (window?.backingScaleFactor ?? 2)).fill()
        }
        guard let tint, !isGroupRowStyle else { return }
        tint.setFill()
        dirtyRect.fill(using: .sourceOver)
    }

    override func drawSelection(in dirtyRect: NSRect) {
        super.drawSelection(in: dirtyRect)
        guard let stripe, !isGroupRowStyle else { return }
        stripe.setFill()
        // The row's whole height, at its edge: selected rows next to each other make one bar.
        NSRect(x: bounds.minX, y: bounds.minY, width: 4, height: bounds.height).fill()
    }
}

extension Notification.Name {
    /// Asks the item table to put its columns back in their first order and widths.
    static let resetItemTableColumns = Notification.Name("PRDeskResetItemTableColumns")
}

private extension NSView {
    func firstDescendant<View: NSView>(of type: View.Type) -> View? {
        for subview in subviews {
            if let match = subview as? View ?? subview.firstDescendant(of: type) { return match }
        }
        return nil
    }
}

/// ⌘V with nothing in the window focused, as after the page that had the focus gave way to
/// another: the app's delegate is the last to be asked for an action.
extension PushDelegate: @MainActor NSUserInterfaceValidations {
    @objc func paste(_ sender: Any?) {
        ItemNSTableView.list(in: NSApp.keyWindow)?.paste(sender)
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        guard item.action == #selector(paste(_:)) else { return true }
        return ItemNSTableView.canPaste(in: NSApp.keyWindow)
    }
}
