import SwiftUI

/// A conversation's outline beside it or in a popover, as the file tree is to a diff: the pushes
/// with what was said after each, the comments with their inline threads. The entry being read is
/// the one selected; picking another goes to it.
struct OutlineView: View {
    @Bindable var state: ConversationState
    /// Room left under the last row, for a bar over the tree's foot.
    var bottomRoom: CGFloat = 0
    /// Beside the page on an iPad (`TreeList.isColumn`).
    var isColumn = false
    /// Called once an entry is picked, for what the tree is in to go away.
    var onPick: () -> Void = {}

    /// The row selected: the entry being read, or a push clicked.
    @State private var selection: String?

    var body: some View {
        let filter = filter
        let nodes = state.outline.nodes(filter)
        let current = state.currentEntry.flatMap { ConversationOutline.row(for: $0, in: nodes, isOpen: { isOpen($0, filter) }) }
        VStack(spacing: 0) {
            if filters.count > 1 {
                filterPicker
                Divider()
            }
            ScrollViewReader { proxy in
                TreeList(
                    nodes: nodes, selection: $selection, isColumn: isColumn,
                    isOpen: { isOpen($0, filter) }, toggle: { toggle($0, filter) }, isFolder: \.isFolder, pickAgain: go
                ) {
                    OutlineLabel(node: $0, symbolWidth: TreeMetrics.symbolWidth(isColumn: isColumn))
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
        }
        #if os(iOS)
            // The popover is on a button in a bar, whose symbols are a size larger.
            .imageScale(.medium)
        #endif
    }

    private func go(_ node: ConversationOutline.Node) {
        // Several reviews in one row begin with the first.
        if case .reviews = node.kind, let first = node.children.first { state.open(first.id) } else { state.open(node.id) }
        onPick()
    }

    private static func node(_ id: String, in nodes: [ConversationOutline.Node]) -> ConversationOutline.Node? {
        for node in nodes {
            if node.id == id { return node }
            if let found = Self.node(id, in: node.children) { return found }
        }
        return nil
    }

    /// What a filter found shows wherever it is.
    private func isOpen(_ node: ConversationOutline.Node, _ filter: ConversationOutline.Filter) -> Bool {
        filter != .all || !state.folded.contains(node.id)
    }

    private func toggle(_ node: ConversationOutline.Node, _ filter: ConversationOutline.Filter) {
        guard filter == .all else { return }
        if state.folded.remove(node.id) == nil { state.folded.insert(node.id) }
    }

    // MARK: Filter

    /// Those there is something to find with.
    private var filters: [ConversationOutline.Filter] {
        ConversationOutline.Filter.allCases.filter { state.outline.count($0) != 0 }
    }

    /// The one picked, unless nothing is left for it (the last thread was resolved).
    private var filter: ConversationOutline.Filter { filters.contains(state.filter) ? state.filter : .all }

    private var filterPicker: some View {
        Picker("Show", selection: Binding(get: { filter }, set: { state.filter = $0 })) {
            ForEach(filters, id: \.self) { filter in
                Text(title(filter)).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        #if os(macOS)
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        #else
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
        #endif
    }

    private func title(_ filter: ConversationOutline.Filter) -> String {
        switch filter {
        case .all: "All"
        case .unresolved: "Unresolved \(state.outline.unresolvedCount)"
        case .new: "New \(state.outline.newCount)"
        }
    }
}

extension ConversationOutline.Node: TreeNode {
    var subnodes: [Self]? { children.isEmpty ? nil : children }
    /// A push with what came after it: a click folds it. One with nothing after it is gone to.
    fileprivate var isFolder: Bool { isSection && !children.isEmpty }
}

private struct OutlineLabel: View {
    let node: ConversationOutline.Node
    let symbolWidth: CGFloat

    var body: some View {
        HStack(spacing: 6) {
            switch node.kind {
            case let .section(symbol):
                icon(symbol)
                Text(node.title).foregroundStyle(.secondaryText).frame(maxWidth: .infinity, alignment: .leading)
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
            if node.isNew {
                Circle().fill(.blue).frame(width: 6, height: 6).accessibilityLabel("New")
            }
        }
        .lineLimit(1)
        .help(help)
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
        let resolved: String? = switch node.kind {
        case .lone(_, true), .thread(true): "Resolved"
        default: nil
        }
        return [[login, age].compactMap(\.self).joined(separator: ", "), node.tooltip ?? node.title, resolved]
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
