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
        @State private var slide = FoldSlide()

        /// Rows of our own, to look as the Mac's sidebar does. The system's sidebar list was tried:
        /// here it has its arrows at the trailing end, large and black, and rows no less than 37 pt
        /// high, whatever `sidebarRowSize` and `defaultMinListRowHeight` say.
        var body: some View {
            ScrollView {
                Group {
                    // Made only as they come in sight, rows are missing from a folder's sheet as it
                    // slides, where it is taller than the room there is. All of them made, every
                    // change of the row selected takes longer as the diff scrolls (25 ms with 220
                    // rows, for 7), so only in a tree of the size nearly every PR has.
                    if hasAllRows {
                        VStack(spacing: 0) { rows }
                    } else {
                        LazyVStack(spacing: 0) { rows }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .font(TreeMetrics.font(isColumn: isColumn))
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.visibleRect.maxY } action: { slide.visibleEnd = $1 }
            .clipped()
        }

        private var hasAllRows: Bool { count(nodes) <= 80 }

        private var rows: some View {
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
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { slide.rowHeight = $0 }
                .transition(FoldTransition(id: row.id, slide: slide))
            }
        }

        private func count(_ nodes: [Node]) -> Int { nodes.reduce(nodes.count) { $0 + count($1.subnodes ?? []) } }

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
            slide.rows = rows(node.subnodes ?? [], depth: 0).map(\.id)
            slide.height = CGFloat(slide.rows.count) * slide.rowHeight
            if !hasAllRows, let index = rows(nodes, depth: 0).firstIndex(where: { $0.id == node.id }) {
                slide.height = min(slide.height, max(slide.visibleEnd - CGFloat(index + 1) * slide.rowHeight, 0))
            }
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
    /// What is being folded or unfolded: the rows in it from top to bottom, all of one height. Written
    /// before the change, as the rows ask while they come or go; not observed.
    @MainActor
    private final class FoldSlide {
        var rows: [String] = []
        /// How far they go: all of their height, or as much of it as is in sight.
        var height: CGFloat = 0
        var rowHeight: CGFloat = 0
        /// Where in the tree what is in sight ends.
        var visibleEnd: CGFloat = 0
    }

    /// The rows in a folder come out from under it, and go back, as one sheet with the rows below, as
    /// the Mac's list has it. (Left to itself a row fades in its place, and those below pass over it.)
    private struct FoldTransition: Transition {
        let id: String
        let slide: FoldSlide

        func body(content: Content, phase: TransitionPhase) -> some View {
            let index = slide.rows.firstIndex(of: id)
            content.modifier(UnderFolder(
                share: phase.isIdentity || index == nil ? 0 : 1,
                height: slide.height, top: CGFloat(index ?? 0) * slide.rowHeight
            ))
        }
    }

    private struct UnderFolder: ViewModifier, Animatable {
        /// How much of the sheet is under the folder.
        var share: CGFloat
        /// How far the sheet goes, and where in it the row begins.
        let height: CGFloat
        let top: CGFloat

        nonisolated var animatableData: CGFloat {
            get { share }
            set { share = newValue }
        }

        func body(content: Content) -> some View {
            let away = share * height
            content.clipShape(BelowEdge(edge: away - top)).offset(y: -away)
        }
    }

    /// What of a row is below the folder's own.
    private struct BelowEdge: Shape {
        let edge: CGFloat

        nonisolated func path(in rect: CGRect) -> Path {
            let hidden = min(max(edge, 0), rect.height)
            return Path(CGRect(x: rect.minX, y: rect.minY + hidden, width: rect.width, height: rect.height - hidden))
        }
    }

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
