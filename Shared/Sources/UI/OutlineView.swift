import SwiftUI

/// A conversation's outline beside it or in a popover, as the file tree is to a diff: the pushes
/// with what was said after each, the comments with their inline threads. The entry being read is
/// the one selected; picking another goes to it.
struct OutlineView: View {
    let state: ConversationState
    /// Room left under the last row, for a bar over the tree's foot.
    var bottomRoom: CGFloat = 0
    /// Beside the page on an iPad (`TreeList.isColumn`).
    var isColumn = false
    /// Called once an entry is picked, for what the tree is in to go away.
    var onPick: () -> Void = {}

    /// The row selected: the entry being read, or a push clicked.
    @State private var selection: String?

    var body: some View {
        let nodes = state.outline.nodes
        let current = state.currentEntry.flatMap { ConversationOutline.row(for: $0, in: nodes, isOpen: isOpen) }
        ScrollViewReader { proxy in
            TreeList(
                nodes: nodes, selection: $selection, isColumn: isColumn,
                isOpen: isOpen, toggle: toggle, isFolder: \.isFolder, pickAgain: go
            ) {
                OutlineLabel(node: $0, isNew: state.isNew($0), symbolWidth: TreeMetrics.symbolWidth(isColumn: isColumn))
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, bottomRoom, for: .scrollContent)
            .onChange(of: selection) { _, selection in
                guard let selection, selection != current, let node = Self.node(selection, in: nodes), !node.isFolder else { return }
                go(node)
            }
            .onChange(of: current, initial: true) { _, current in
                guard selection != current else { return }
                selection = current
                // As far as it takes to be in sight, and no further; for the first entry the
                // tree's own top.
                if let current { proxy.scrollTo(current == nodes.first?.children.first?.id ? nodes[0].id : current) }
            }
        }
        #if os(iOS)
            // The popover is on a button in a bar, whose symbols are a size larger.
            .imageScale(.medium)
        #endif
    }

    private func go(_ node: ConversationOutline.Node) {
        // Several reviews in one row begin with the first.
        if case .reviews = node.kind, let first = node.children.first { state.open(first) } else { state.open(node) }
        onPick()
    }

    private static func node(_ id: String, in nodes: [ConversationOutline.Node]) -> ConversationOutline.Node? {
        for node in nodes {
            if node.id == id { return node }
            if let found = Self.node(id, in: node.children) { return found }
        }
        return nil
    }

    private func isOpen(_ node: ConversationOutline.Node) -> Bool { !state.folded.contains(node.id) }

    private func toggle(_ node: ConversationOutline.Node) {
        if state.folded.remove(node.id) == nil { state.folded.insert(node.id) }
    }
}

extension ConversationOutline.Node: TreeNode {
    var subnodes: [Self]? { children.isEmpty ? nil : children }
    /// A push with what came after it: a click folds it. One with nothing after it is gone to.
    fileprivate var isFolder: Bool { isSection && !children.isEmpty }
}

private struct OutlineLabel: View {
    let node: ConversationOutline.Node
    let isNew: Bool
    let symbolWidth: CGFloat

    var body: some View {
        HStack(spacing: 6) {
            switch node.kind {
            case let .section(symbol):
                icon(symbol)
                Text("\(node.title)\(node.sha.map { Text(" \(Text($0).monospaced())") } ?? Text(""))")
                    .foregroundStyle(.secondaryText).frame(maxWidth: .infinity, alignment: .leading)
            case let .entry(login, verdict):
                avatar(login)
                title
                if let verdict { mark(verdict) }
            case let .reviews(login):
                avatar(login)
                title
            case let .lone(login, isResolved):
                avatar(login)
                place(isResolved)
            case let .thread(isResolved):
                icon("text.bubble")
                place(isResolved)
            case .heading:
                title
            }
            if node.isSection, let at = node.at {
                Text(at.compactAge()).font(.caption.monospacedDigit()).foregroundStyle(.tertiaryText)
            }
            // Resolved, it is over whatever became of the lines.
            if node.isOutdated, !isResolved {
                Image(systemName: "clock.arrow.circlepath").font(.caption2).foregroundStyle(.tertiaryText).accessibilityLabel("Outdated")
            }
            if isNew {
                Circle().fill(.blue).frame(width: 6, height: 6).accessibilityLabel("New")
            }
        }
        .lineLimit(1)
        .help(help)
    }

    private var isResolved: Bool {
        switch node.kind {
        case .lone(_, true), .thread(true): true
        default: false
        }
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).foregroundStyle(.secondaryText).frame(width: symbolWidth).accessibilityHidden(true)
    }

    private func avatar(_ login: String?) -> some View {
        AvatarView(login: login, size: symbolWidth - 1).frame(width: symbolWidth).accessibilityLabel(login ?? "ghost")
    }

    /// A thread's file and line, whose end says which.
    private func place(_ isResolved: Bool) -> some View {
        Text(node.title)
            .truncationMode(.middle)
            .foregroundStyle(isResolved ? AnyShapeStyle(.tertiaryText) : AnyShapeStyle(.primary))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Said to be primary: a sidebar's rows are grayer left to themselves.
    private var title: some View {
        Text(node.title).foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func mark(_ verdict: ConversationOutline.Node.Verdict) -> some View {
        Image(systemName: verdict == .approved ? "checkmark" : "xmark")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(verdict == .approved ? .green : .red)
            .accessibilityLabel(verdict == .approved ? "Approved" : "Requested Changes")
    }

    private var help: String {
        let login: String? = switch node.kind {
        case let .entry(login, _), let .lone(login, _), let .reviews(login): login ?? "ghost"
        default: nil
        }
        let age = node.at.map { "\($0.compactAge()) ago" }
        let state = [isResolved ? "Resolved" : nil, node.isOutdated ? "Outdated: the code has changed since" : nil].compactMap(\.self).joined(separator: ", ")
        return [[login, age].compactMap(\.self).joined(separator: ", "), node.tooltip ?? [node.title, node.sha].compactMap(\.self).joined(separator: " "), state]
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

extension View {
    /// Has the conversation go to the place in it that a link names, now or once the detail has it.
    func followsLink(_ opened: OpenedLink?, to place: TimelineDocument.Place?, detail: ItemDetail, state: ConversationState) -> some View {
        modifier(FollowsLink(opened: opened, place: place, detail: detail, state: state))
    }
}

extension View {
    /// Tells the conversation while it is in front of the viewer, which is when new entries count as
    /// read.
    func tellsInSight(_ state: ConversationState, of item: Item) -> some View { modifier(TellsInSight(state: state, item: item)) }
}

private struct TellsInSight: ViewModifier {
    @Environment(AppModel.self) private var model
    let state: ConversationState
    let item: Item
    @State private var isActive = Platform.isFrontmost

    func body(content: Content) -> some View {
        // On an iPad the page is there beside the Commits tab's, off the pane.
        let isInSight = isActive && (item.kind == .issue || model.detailTab == .conversation)
        content
            .onReceive(NotificationCenter.default.publisher(for: Platform.didBecomeActive)) { _ in isActive = true }
            .onReceive(NotificationCenter.default.publisher(for: Platform.willResignActive)) { _ in isActive = false }
            .onChange(of: InSight(itemID: item.id, isInSight: isInSight), initial: true) { state.isInSight = isInSight }
            .onDisappear { state.isInSight = false }
    }

    private struct InSight: Equatable {
        var itemID: Item.ID
        var isInSight: Bool
    }
}

private struct FollowsLink: ViewModifier {
    @Environment(AppModel.self) private var model
    let opened: OpenedLink?
    let place: TimelineDocument.Place?
    let detail: ItemDetail
    let state: ConversationState

    private struct Trigger: Equatable {
        var link: OpenedLink.ID?
        var place: TimelineDocument.Place?
        var fetchedAt: Date
    }

    func body(content: Content) -> some View {
        content.onChange(of: Trigger(link: opened?.id, place: place, fetchedAt: detail.fetchedAt), initial: true) {
            if let opened { state.follow(opened, to: place, detailFrom: detail.fetchedAt, model: model) }
        }
    }
}
