import SwiftUI

/// What a tree beside a page is made of: the files of a diff, a conversation's outline.
protocol TreeNode: Identifiable where ID == String {
    /// What is in it; nil for a row with nothing to unfold.
    var subnodes: [Self]? { get }
}

/// The rows of a tree beside a page, or in a popover (a sheet on a phone): on the Mac the system's
/// sidebar list, on iOS rows of our own that look like it.
struct TreeList<Node: TreeNode, Label: View, Menu: View>: View {
    let nodes: [Node]
    @Binding var selection: String?
    /// Beside the page on an iPad: as dense as the page is. In a popover or a sheet the rows have a
    /// finger's height.
    var isColumn = false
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
            List(selection: $selection) {
                ForEach(nodes) { TreeRow(node: $0, tree: self) }
                    .background(KeyboardRefusal())
            }
            .listStyle(.sidebar)
            .environment(\.sidebarRowSize, .small)
            .font(TreeMetrics.font(isColumn: isColumn))
        }
    #else
        /// Rows of our own, to look as the Mac's sidebar does. The system's sidebar list was tried:
        /// here it has its arrows at the trailing end, large and black, and rows no less than 37 pt
        /// high, whatever `sidebarRowSize` and `defaultMinListRowHeight` say.
        var body: some View {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows(nodes, depth: 0)) { row in
                        Button { pick(row.node) } label: {
                            HStack(spacing: 6) {
                                arrow(row)
                                label(row.node)
                            }
                            .frame(minHeight: isColumn ? 30 : 42)
                        }
                        .buttonStyle(TreeButtonStyle(isSelected: row.id == selection))
                        .contextMenu { menu(row.node) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .font(TreeMetrics.font(isColumn: isColumn))
            }
            .clipped()
        }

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
                withAnimation(.snappy(duration: 0.2)) { toggle(node) }
            } else if selection == node.id {
                pickAgain(node)
            } else {
                selection = node.id
            }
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
                    TapGesture().onEnded { withAnimation(.snappy(duration: 0.2)) { toggle(row.node) } },
                    isEnabled: isOpen != nil && !isFolder(row.node)
                )
                .padding(.leading, -8)
                .padding(.vertical, -10)
                .accessibilityHidden(true)
        }
    #endif
}

@MainActor
enum TreeMetrics {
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
                            // The system's own click is on the triangle alone.
                            tree.label(node)
                                .contentShape(Rectangle())
                                .simultaneousGesture(TapGesture().onEnded { tree.toggle(node) })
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
