import SwiftUI

/// What a tree beside a page is made of: the files of a diff, a conversation's outline.
protocol TreeNode: Identifiable where ID == String {
    /// What is in it; nil for a row with nothing to unfold.
    var subnodes: [Self]? { get }
}

/// The rows of a tree beside a page, or in a popover (a sheet on a phone): on the Mac the system's
/// sidebar list, on iOS rows of our own that look like it. The row selected is kept in sight.
struct TreeList<Node: TreeNode, Label: View, Menu: View>: View {
    let nodes: [Node]
    @Binding var selection: String?
    /// Beside the page on an iPad: as dense as the page is. In a popover or a sheet the rows have a
    /// finger's height.
    var isColumn = false
    /// Left under the last row, for a bar over the tree's foot.
    var bottomRoom: CGFloat = 0
    let isOpen: (Node) -> Bool
    let toggle: (Node) -> Void
    /// Nothing but what is in it: a click anywhere folds it, not on its arrow alone.
    let isFolder: (Node) -> Bool
    /// The row selected already, tapped.
    var pickAgain: (Node) -> Void = { _ in }
    @ViewBuilder let label: (Node) -> Label
    /// A row's context menu; none where it is empty.
    @ViewBuilder let menu: (Node) -> Menu

    #if os(macOS)
        var body: some View {
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    ForEach(nodes) { TreeRow(node: $0, tree: self) }
                        .background(KeyboardRefusal())
                }
                .listStyle(.sidebar)
                .environment(\.sidebarRowSize, .small)
                .font(TreeMetrics.font(isColumn: isColumn))
                .onChange(of: selection, initial: true) { reveal(selection, by: proxy) }
            }
        }
    #else
        /// The system's list, but rows of our own to look as the Mac's sidebar does. Its sidebar style was
        /// tried: here it has its arrows at the trailing end, large and black, and rows no less than
        /// 37 pt high, whatever `sidebarRowSize` and `defaultMinListRowHeight` say.
        var body: some View {
            ScrollViewReader { proxy in
                List {
                    ForEach(rows(nodes, depth: 0)) { row in
                        Button { pick(row.node) } label: {
                            HStack(spacing: 6) {
                                arrow(row)
                                label(row.node)
                            }
                            .frame(minHeight: rowHeight)
                        }
                        .buttonStyle(TreeButtonStyle(isSelected: row.id == selection))
                        .contextMenu { menu(row.node) }
                        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                        .listRowSeparator(.hidden)
                        .listRowBackground(isColumn ? Color.pageGround : .clear)
                    }
                }
                .listStyle(.plain)
                .environment(\.defaultMinListRowHeight, rowHeight)
                .font(TreeMetrics.font(isColumn: isColumn))
                .onChange(of: selection, initial: true) { reveal(selection, by: proxy) }
            }
            // Not content margins, which count as in sight when a row is brought there.
            .safeAreaPadding(.bottom, bottomRoom)
            .clipped()
        }

        private var rowHeight: CGFloat { isColumn ? 30 : 42 }

        private struct Row: Identifiable {
            let node: Node
            let depth: Int
            var id: String { node.id }
        }

        /// The nodes from top to bottom, without what is in those that aren't open.
        private func rows(_ nodes: [Node], depth: Int) -> [Row] {
            nodes.flatMap { node in
                [Row(node: node, depth: depth)] + (isOpen(node) ? rows(node.subnodes ?? [], depth: depth + 1) : [])
            }
        }

        private func pick(_ node: Node) {
            if isFolder(node) {
                fold(node)
            } else if selection == node.id {
                pickAgain(node)
            } else {
                selection = node.id
            }
        }

        private func fold(_ node: Node) {
            withAnimation(TreeMetrics.folding) { toggle(node) }
        }

        /// The arrow after the room for the levels above; its room alone in a row with nothing to
        /// unfold, whose symbol is under those of the rows beside it.
        private func arrow(_ row: Row) -> some View {
            let isOpen = row.node.subnodes.map { _ in isOpen(row.node) }
            return Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondaryText)
                .rotationEffect(.degrees(isOpen == true ? 90 : 0))
                .opacity(isOpen == nil ? 0 : 1)
                .frame(width: 10)
                // Where the row itself leads somewhere, the arrow has a finger's room of its own.
                .padding(.vertical, 10)
                .padding(.leading, CGFloat(row.depth) * 14 + 8)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    TapGesture().onEnded { fold(row.node) },
                    isEnabled: isOpen != nil && !isFolder(row.node)
                )
                .padding(.leading, -8)
                .padding(.vertical, -10)
                .accessibilityHidden(true)
        }
    #endif

    /// Brings the row selected in sight, as far as it takes and no further; for the first one the tree
    /// shows from its top. Never give `scrollTo` an optional id: it is no row's, and nothing moves.
    private func reveal(_ id: String?, by proxy: ScrollViewProxy) {
        guard let id, let first = nodes.first else { return }
        proxy.scrollTo(isFirst(id) ? first.id : id)
    }

    /// With nothing over it but what it is in.
    private func isFirst(_ id: String) -> Bool {
        var node = nodes.first
        while let current = node {
            if current.id == id { return true }
            node = current.subnodes?.first
        }
        return false
    }
}

extension View {
    /// The tree beside a page slides in and out as it is shown and put away, the page giving way.
    func slidesTree(_ isShown: Bool) -> some View {
        #if os(macOS)
            // Or it slides out over the list, beside the pane.
            animation(TreeMetrics.sliding, value: isShown).clipped()
        #else
            // Not clipped: the page reaches out of here, under the bars.
            animation(TreeMetrics.sliding, value: isShown)
        #endif
    }
}

@MainActor
enum TreeMetrics {
    static let sliding = Animation.snappy(duration: 0.3)

    /// About as long as the Mac's own list takes when its triangle is clicked.
    static let folding = Animation.snappy(duration: 0.25)

    static func font(isColumn: Bool) -> Font {
        #if os(macOS)
            .callout
        #else
            isColumn ? .footnote : .subheadline
        #endif
    }

    static func symbolWidth(isColumn: Bool) -> CGFloat {
        #if os(macOS)
            16
        #else
            isColumn ? 16 : 20
        #endif
    }
}

#if os(macOS)
    private struct TreeRow<Node: TreeNode, Label: View, Menu: View>: View {
        let node: Node
        let tree: TreeList<Node, Label, Menu>

        var body: some View {
            if let children = node.subnodes {
                DisclosureGroup(isExpanded: Binding(get: { tree.isOpen(node) }, set: { if $0 != tree.isOpen(node) { tree.toggle(node) } })) {
                    ForEach(children) { TreeRow(node: $0, tree: tree) }
                } label: {
                    Group {
                        if tree.isFolder(node) {
                            // The system's own click is on the triangle alone, and so is its animation.
                            tree.label(node)
                                .contentShape(Rectangle())
                                .simultaneousGesture(TapGesture().onEnded { withAnimation(TreeMetrics.folding) { tree.toggle(node) } })
                        } else {
                            tree.label(node)
                        }
                    }
                    .contextMenu { tree.menu(node) }
                }
            } else {
                tree.label(node).contextMenu { tree.menu(node) }.tag(node.id)
            }
        }
    }

    /// Behind a row of a list, keeps the list from taking the keyboard when clicked. The keys stay
    /// with the page (j, k), and the row selected, which only says where one is, stays gray instead
    /// of the accent color. (`focusable(false)` on the list still let a click give it the keyboard.)
    private struct KeyboardRefusal: NSViewRepresentable {
        final class Finder: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                (enclosingScrollView?.documentView as? NSTableView)?.refusesFirstResponder = true
            }
        }

        func makeNSView(context _: Context) -> Finder { Finder() }
        func updateNSView(_: Finder, context _: Context) {}
    }
#else
    private struct TreeButtonStyle: ButtonStyle {
        let isSelected: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .padding(.horizontal, 6)
                .background(
                    Color(uiColor: isSelected ? .systemFill : configuration.isPressed ? .quaternarySystemFill : .clear),
                    in: .rect(cornerRadius: 7, style: .continuous)
                )
                .contentShape(.rect)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    /// A tree's column beside a page that has the chrome over its top scroll away with it: from
    /// below the chrome to the window's foot, under the bar there, and up with the chrome as that
    /// leaves.
    struct ScrollingTree<Tree: View>: View {
        @Environment(PageScroll.self) private var scroll: PageScroll?
        /// Given the room to leave under the last row, for the bar.
        @ViewBuilder let tree: (_ bottomRoom: CGFloat) -> Tree

        var body: some View {
            // By numbers: the page's insets are the pager's own padding, which a view here can
            // read but not lay itself out under.
            GeometryReader { proxy in
                let away = min(scroll?.offset ?? 0, scroll?.chromeHeight ?? 0)
                HStack(spacing: 0) {
                    tree(proxy.safeAreaInsets.bottom)
                    Divider()
                }
                // The page's: a sidebar of its, the cards standing out beside it.
                .background(Color.pageGround)
                .frame(height: proxy.size.height + away + proxy.safeAreaInsets.bottom)
                .offset(y: -away)
            }
        }
    }
#endif
