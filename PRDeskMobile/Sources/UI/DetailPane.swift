import SwiftUI

/// The selected item: its header, then Conversation / Commits / Files, as in the Mac's detail
/// pane. Beside the list or under it in a split view, pushed over it on a phone; either way it
/// shows the model's selection, and its pages belong to the desk, so a layout change keeps them.
///
/// The page gets the whole pane: the header lies over its top and scrolls away with it, under
/// the bar, whose title then names the item; the composer stays folded into a button in the bar
/// at the pane's foot until asked for.
struct DetailPane: View {
    @Environment(AppModel.self) private var model
    let pages: DetailPages
    /// The bar has room for the item's linked PR, session and GitHub beside the menu (not a
    /// phone's, where they are in the menu).
    var showsLinks = true
    /// The pane says how a write goes; not while the list floats over it, which covers half of
    /// that and says so itself (`SyncStatusButton`).
    var showsWrites = true
    @AppStorage("showAutomated") private var showAutomated = false
    @State private var scrolls = PaneScrolls()
    /// How much of the pane the system's bars cover, which the pages reach under.
    @State private var bars = EdgeInsets()
    @State private var headerHeight: CGFloat = 0
    /// The composer is open over the conversation's foot, and how tall it is.
    @State private var isComposing = false
    @State private var composerHeight: CGFloat = 0
    /// The pane's height between the bars, and the keyboard when it is up.
    @State private var paneHeight: CGFloat = 0
    @State private var renameText: String?
    /// The pane is wide enough for the file tree to be beside the diff.
    @State private var hasRoomForTree = false

    typealias Tab = AppModel.DetailTab

    // The body doesn't read the tab showing (the views that need it do): a change of tab then
    // leaves the bar's items alone, and the segments' own animation runs to its end.
    var body: some View {
        Group {
            if let item = model.selectedItem {
                content(item)
                    // Under the pages, whose web views are clear: their ground, from where the
                    // header and a tab's own bars end down to the window's foot. It follows
                    // them as they move with the page, so the header and the bar stay on the
                    // pane's own white, as the list's are.
                    .background {
                        ActivePage(scrolls: scrolls, item: item) { scroll in
                            VStack(spacing: 0) {
                                Color.clear.frame(height: max(0, scroll.chromeHeight - min(headerOffset(scroll), 3000)))
                                Color.pageGround.ignoresSafeArea(edges: .bottom)
                            }
                            .animation(.snappy(duration: 0.25), value: headerLift)
                        }
                    }
                    // Laid over the pages rather than inset above them: a scroll view of pages
                    // would start each below it, and every page leaves it room itself. Clipped
                    // at the bar's edge, so it leaves under the bar as a page's top does and
                    // never shows through the bar's buttons.
                    .overlay(alignment: .top) {
                        ActivePage(scrolls: scrolls, item: item) { scroll in
                            VStack(spacing: 0) {
                                DetailHeader(item: item) { scrolls.setTitleExtent($0) }
                                if item.kind == .pullRequest {
                                    DetailTabs().padding(.horizontal, 12).padding(.bottom, 8)
                                }
                                Divider()
                            }
                            .background(Color(uiColor: .systemBackground))
                            // Over every tab's page, each of which leaves it room at its top.
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                headerHeight = $0
                                scrolls.setHeader(height: $0)
                            }
                            // It goes with the page showing, up and away or down when pulled,
                            // and out of the composer's way.
                            .offset(y: -min(headerOffset(scroll), 3000))
                            .animation(.snappy(duration: 0.25), value: headerLift)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .clipped()
                    }
                    .onChange(of: item.id) {
                        if item.kind == .issue { model.detailTab = .conversation }
                        isComposing = false
                    }
                    // Asked for by key (c): the composer opens, in the conversation.
                    .onChange(of: model.composerFocusRequest) { compose(item) }
                    .toolbar { toolbar(item) }
                    .toolbarVisibility(isComposing ? .hidden : .automatic, for: .bottomBar)
                    // The page goes up with the header where it can, so the room the header
                    // leaves shows the conversation rather than the page's empty top.
                    .onChange(of: headerLift) { _, lift in
                        let scrollView = pages.timeline.webView.scrollView
                        let end = scrollView.contentSize.height - scrollView.bounds.height
                        let target = min(lift, end)
                        if scrollView.contentOffset.y < target {
                            scrollView.setContentOffset(CGPoint(x: 0, y: target), animated: true)
                        }
                    }
                    .alert("Rename", isPresented: Binding(get: { renameText != nil }, set: { if !$0 { renameText = nil } })) {
                        TextField("Title", text: Binding(get: { renameText ?? "" }, set: { renameText = $0 }))
                        Button("Rename") {
                            if let renameText { model.rename(item, to: renameText) }
                            renameText = nil
                        }
                        Button("Cancel", role: .cancel) { renameText = nil }
                    }
            } else {
                ContentUnavailableView("No Selection", systemImage: "rectangle.righthalf.inset.filled", description: Text("Select a PR or issue."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Over the bar at the pane's foot, or over the composer, above the keyboard.
        .overlay(alignment: .bottom) {
            WriteStatus(isShown: showsWrites)
                .padding(.bottom, isComposing ? composerHeight + 8 : 8)
                .padding(.horizontal, 16)
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { bars = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { paneHeight = $0 }
        .onGeometryChange(for: Bool.self) { $0.size.width >= CommitsState.widthForTree } action: { hasRoomForTree = $0 }
        .navigationBarTitleDisplayMode(.inline)
    }

    /// How far the header moves up for the composer: all of itself where the pane, with the
    /// keyboard up, has no room for both (an iPad mini on its side), or the field being typed in
    /// would lie under it.
    private var headerLift: CGFloat {
        isComposing && paneHeight - headerHeight < composerHeight + 60 ? headerHeight : 0
    }

    /// How far up the header is: with the page, down too when that is pulled past its top, which
    /// makes the room the system's refresh control shows in.
    private func headerOffset(_ scroll: PageScroll) -> CGFloat {
        headerLift > 0 ? max(scroll.offset, headerLift) : scroll.offset
    }

    /// Opens the composer, in the conversation.
    private func compose(_ item: Item) {
        guard !isComposing else { return }
        if item.kind == .pullRequest { model.detailTab = .conversation }
        withAnimation(.snappy(duration: 0.25)) { isComposing = true }
    }

    /// In the pane's bar: the item in two lines once the header's title has scrolled under the
    /// bar, the item elsewhere (its linked PR, its agent session, GitHub), and everything else about it. In the
    /// bar at the pane's foot, back and forward, and the composer's button while it is folded away.
    @ToolbarContentBuilder
    private func toolbar(_ item: Item) -> some ToolbarContent {
        // In the title's own place, which the system keeps between the bar's buttons.
        ToolbarItem(placement: .title) {
            ActivePage(scrolls: scrolls, item: item) { scroll in
                BarTitle(item: item, isShown: scroll.isChromeAway || headerLift > 0) { scrollToTop(item) }
            }
        }
        // One capsule for where else the item is, where the bar has the room; the menu in one
        // of its own.
        if showsLinks {
            ToolbarItemGroup(placement: .topBarTrailing) {
                LinkedPRButton(item: item)
                SessionButton(item: item) { Label("Open Agent Session", systemImage: "terminal") }
                Button("Open on GitHub", systemImage: "arrow.up.right") { model.perform(.openInBrowser, on: item.id) }
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("More", systemImage: "ellipsis") {
                ItemMenu(item: item, model: model, refresh: { model.refreshDetail() }) { renameText = item.title }
                Section("Conversation") {
                    Toggle("Show Automated", isOn: $showAutomated)
                    Button("Expand All", systemImage: "rectangle.expand.vertical") { pages.timeline.run("PRDesk.setAllCards(true)") }
                    Button("Collapse All", systemImage: "rectangle.compress.vertical") { pages.timeline.run("PRDesk.setAllCards(false)") }
                }
            }
        }
        // Back and forward in one capsule, once there is either; then both, so neither moves from
        // under a finger that goes on tapping.
        if model.canGoBack || model.canGoForward {
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Back", systemImage: "chevron.backward") { model.goBack() }
                    .disabled(!model.canGoBack)
                Button("Forward", systemImage: "chevron.forward") { model.goForward() }
                    .disabled(!model.canGoForward)
            }
        }
        // One for both tabs, of the page showing: an item that came and went with the tab would have
        // the bar made again, and cut the tabs' own animation short.
        ToolbarSpacer(.fixed, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            TreeButton(
                conversation: pages.conversation(of: item), review: item.kind == .pullRequest ? pages.review(of: item) : nil,
                hasRoom: hasRoomForTree
            )
        }
        // Always there, and the bar hidden while the composer is open: taking the item out as
        // the keyboard came up left the pane laid out a hundred points too high.
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            ComposeButton(item: item) { compose(item) }
        }
    }

    /// Read when touched, not by the body.
    private func scrollToTop(_ item: Item) {
        let page = switch item.kind == .issue ? .conversation : model.detailTab {
        case .conversation: pages.timeline
        case .commits: pages.commits
        }
        page.run("scrollTo({ top: 0, behavior: 'smooth' })")
    }

    @ViewBuilder
    private func content(_ item: Item) -> some View {
        if let detail = model.detail, detail.id == item.id {
            if item.kind == .issue {
                conversation(item, detail)
                    // As in the pager's pages: what isn't the web view keeps clear of the header.
                    .safeAreaPadding(.top, headerHeight)
                    .environment(scrolls.conversation)
            } else {
                DetailPager(item: item, detail: detail, pages: pages, scrolls: scrolls, bars: bars, headerHeight: headerHeight) {
                    conversation(item, detail)
                }
            }
        } else if case let .failed(message) = model.detailState {
            ContentUnavailableView {
                Label("Couldn't load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Retry") { model.loadDetail(force: true) }
            }
            // In the middle of what the header, an overlay, leaves of the pane.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaPadding(.top, headerHeight)
        } else {
            DelayedProgressView()
                .safeAreaPadding(.top, headerHeight)
        }
    }

    /// The conversation, with the composer over its foot when open, which the page leaves room
    /// under its end for.
    private func conversation(_ item: Item, _ detail: ItemDetail) -> some View {
        Conversation(item: item, detail: detail, state: pages.conversation(of: item), showAutomated: showAutomated)
            .overlay(alignment: .bottom) {
                if isComposing {
                    composer(item, detail)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onChange(of: isComposing, initial: true) { setBottomRoom() }
            .onChange(of: composerHeight) { setBottomRoom() }
            // A comment that went out leaves nothing to keep the composer open for.
            .onChange(of: detail.entries.count) {
                withAnimation(.snappy(duration: 0.25)) { isComposing = false }
            }
    }

    /// Room under the last comment for the composer over the page's foot (the bar there is the
    /// system's, which the page keeps clear of already).
    private func setBottomRoom() {
        scrolls.conversation.bottomRoom = isComposing ? composerHeight + 12 : 0
    }

    /// The composer, open: the Mac's, on one card of glass floating over the page (and over the
    /// keyboard), its buttons the system's glass ones. One of them folds it away again; what is
    /// written stays as the item's draft.
    private func composer(_ item: Item, _ detail: ItemDetail) -> some View {
        ComposerView(item: item, detail: detail) {
            withAnimation(.snappy(duration: 0.25)) { isComposing = false }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
        .onAppear { model.requestComposerFocus() }
    }
}

/// The item in the pane's bar while its header is out of sight, from the bar's leading end: its
/// state and title, and under them its number, who wrote it (picture, name, marks of trust) and
/// how big it is, as a row of the list has them. It fades in and out; touching it goes back to
/// the top.
private struct BarTitle: View {
    @Environment(AppModel.self) private var model
    let item: Item
    let isShown: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    StateIconView(item: item, size: 13, isMerging: model.isMerging(item))
                    Text(itemTitle: item.title, shortenedTags: true, codeFont: .footnote.monospaced(), tagStyle: .secondaryText)
                }
                .font(.subheadline.weight(.semibold))
                HStack(spacing: 4) {
                    Text("#\(String(item.number))")
                    AvatarView(login: item.author, size: 14)
                    Text(item.author ?? "ghost")
                    BadgeIcons(login: item.author, size: 11)
                    if item.isDraft, item.isOpen { Text("· Draft") }
                    if let additions = item.additions, let deletions = item.deletions {
                        Text("·")
                        Text("+\(additions)").foregroundStyle(Color.diffAdded)
                        Text("−\(deletions)").foregroundStyle(Color.diffRemoved)
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondaryText)
            }
            .lineLimit(1)
            // The bar centers its title at the width the title asks for. Asking for more than
            // any bar has, it is given all there is between the bar's buttons, and the text
            // goes to the leading end of that. (The system's own leading title, `.inlineLarge`,
            // is for a title of plain text, not a view.)
            .frame(idealWidth: 4000, maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
        .accessibilityHidden(!isShown)
        .accessibilityHint("Scrolls to the top")
        .animation(.easeInOut(duration: 0.2), value: isShown)
    }
}

/// Goes to the other end of a parity pair; not there for an item without one.
private struct LinkedPRButton: View {
    @Environment(AppModel.self) private var model
    let item: Item

    var body: some View {
        if model.linkedPR(of: item) != nil {
            Button("Go to Linked PR", systemImage: "arrow.left.arrow.right") { model.perform(.openLinked, on: item.id) }
        }
    }
}

/// How far each tab's page has scrolled: they are side by side, and each keeps its own place.
@MainActor
private final class PaneScrolls {
    let conversation = PageScroll()
    let commits = PageScroll()
    private let headerID = UUID()

    subscript(tab: AppModel.DetailTab) -> PageScroll {
        switch tab {
        case .conversation: conversation
        case .commits: commits
        }
    }

    /// The pane's header lies over all of them.
    func setHeader(height: CGFloat) {
        for scroll in [conversation, commits] { scroll.setChrome(headerID, height: height) }
    }

    /// How far down the header its title ends: scrolled that far, the bar names the item.
    func setTitleExtent(_ extent: CGFloat) {
        for scroll in [conversation, commits] { scroll.setTitleExtent(extent) }
    }
}

/// Builds with the scroll of the page showing, so that only this view follows the tab.
private struct ActivePage<Content: View>: View {
    @Environment(AppModel.self) private var model
    let scrolls: PaneScrolls
    let item: Item
    @ViewBuilder let content: (PageScroll) -> Content

    var body: some View {
        let tab = item.kind == .issue ? .conversation : model.detailTab
        content(scrolls[tab])
            // Between tabs the header moves to where the other page has it.
            .animation(.snappy(duration: 0.25), value: tab)
    }
}

/// Conversation and Commits as segments. Picking one slides to it.
private struct DetailTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("View", selection: Binding(
            get: { model.detailTab },
            set: { model.detailTab = $0 }
        )) {
            Text("Conversation").tag(AppModel.DetailTab.conversation)
            Text("Commits").tag(AppModel.DetailTab.commits)
        }
        .pickerStyle(.segmented)
    }
}

/// A pull request's two pages side by side, turned like pages: by a swipe, or by the tabs.
private struct DetailPager<Conversation: View>: View {
    @Environment(AppModel.self) private var model
    let item: Item
    let detail: ItemDetail
    let pages: DetailPages
    let scrolls: PaneScrolls
    let bars: EdgeInsets
    /// The pane's header, laid over the pages' tops.
    let headerHeight: CGFloat
    @ViewBuilder let conversation: Conversation
    /// The tabs shown for this item, or begun to be swiped to: the others load nothing yet.
    @State private var opened: Set<AppModel.DetailTab> = []
    @State private var position = ScrollPosition(idType: AppModel.DetailTab.self)

    var body: some View {
        // What lies over the pane's sides: on an iPad on its side, the list (the detail's
        // column runs under it).
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            pager(sides: insets.leading + insets.trailing, leading: insets.leading)
        }
    }

    /// The pages, each the scroll view's width (the window's) with its content clear of what
    /// lies over the sides, and overlapping by that much, so one page's content runs on from the
    /// other's. Left to itself a scroll view reaches under the sides and insets its content:
    /// pages as wide as the pane were then paged by the window's width, and on an iPad on its
    /// side a swipe settled back on the conversation, and so did a turn. The system's paging
    /// still steps by the window's width: with two pages the second is the furthest the pages
    /// go, so a swipe lands on it, but where the list is beside them a slow drag back turns
    /// the page from a third of the way (a snapping of our own lost the system's feel).
    private func pager(sides: CGFloat, leading: CGFloat) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: -sides) {
                page(.conversation, sides: sides, leading: leading) { conversation }
                // Its own per item, so the selection and the chosen range don't carry over.
                page(.commits, sides: sides, leading: leading) { CommitsView(item: item, detail: detail, state: pages.review(of: item)).id(item.id) }
            }
            .scrollTargetLayout()
            .background(FirstPageEdgeYield())
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition($position)
        .scrollIndicators(.hidden)
        .ignoresSafeArea(.container, edges: .horizontal)
        // A scroll view keeps its content clear of the bars; the pages reach under them
        // (`page`), so nothing is clipped there, only at the pane's sides.
        .scrollClipDisabled()
        .clipShape(SideClip())
        .onChange(of: item.id, initial: true) {
            opened = [model.detailTab]
            position.scrollTo(id: model.detailTab)
        }
        // Turned, or the list shown or put away: the pages change width, and the offset, kept
        // in points, no longer lies on a page. The pager holds the tab's page.
        .onChange(of: sides) { position.scrollTo(id: model.detailTab) }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
            position.scrollTo(id: model.detailTab)
        }
        // A tab picked (a segment, a key): slide to its page.
        .onChange(of: model.detailTab) { _, tab in
            opened.insert(tab)
            if position.viewID(type: AppModel.DetailTab.self) != tab {
                withAnimation(.snappy(duration: 0.3)) { position.scrollTo(id: tab) }
            }
        }
        // A page swiped to: that is the tab now.
        .onChange(of: position.viewID(type: AppModel.DetailTab.self)) { _, tab in
            if let tab, tab != model.detailTab { model.detailTab = tab }
        }
        // Come to rest after a touch, the page showing is the tab, whatever was asked for: a
        // touch that stops a slide half way leaves the position naming the page it was sliding
        // to. Only after a touch: a pager just made is at rest on its first page for a moment
        // before it goes to the tab asked for, which this then took back (a link to a PR's
        // files opened its conversation on a phone).
        .onScrollPhaseChange { old, phase, context in
            // A page's step: its width less the overlap.
            let step = context.geometry.containerSize.width - sides
            guard phase == .idle, old != .idle, old != .animating, step > 0 else { return }
            let tabs: [AppModel.DetailTab] = [.conversation, .commits]
            let index = Int((context.geometry.contentOffset.x / step).rounded())
            let tab = tabs[min(max(index, 0), tabs.count - 1)]
            if tab != model.detailTab { model.detailTab = tab }
        }
    }

    private func page(_ tab: AppModel.DetailTab, sides: CGFloat, leading: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        ZStack {
            if opened.contains(tab) { content() }
        }
        // The page fills the pane from the window's top to its foot. What it lays out by the
        // safe area (a tab's own bar, the composer) keeps clear of the bars and the header; its
        // web view ignores that and lies under them all.
        .safeAreaPadding(.top, bars.top + headerHeight)
        .safeAreaPadding(.bottom, bars.bottom)
        .frame(maxHeight: .infinity)
        .padding(.top, -bars.top)
        .padding(.bottom, -bars.bottom)
        // The content, not the page: pages overlap by the sides.
        .onScrollVisibilityChange(threshold: 0.02) { if $0 { opened.insert(tab) } }
        .padding(.leading, leading)
        .padding(.trailing, sides - leading)
        .containerRelativeFrame(.horizontal)
        .environment(scrolls[tab])
        .id(tab)
    }
}

/// Leaves a swipe from the window's leading edge on the first page to the system, which pulls
/// the list out over the detail (or goes back to it on a phone). The pager's pan took it and
/// only bounced: the system's edge recognizer gives way to a scroll view's pan once that begins,
/// whatever the pan then does (bounces off or not, made to wait on another recognizer or not;
/// tried in a simulator). So a touch that lands in the edge's strip while the first page shows
/// turns the pan off until it lifts. Anywhere else, and on the other pages, a swipe turns pages.
///
/// A view of no size in the pager's content, which finds the pager's scroll view among its
/// ancestors and gives it a recognizer that only watches touches.
private struct FirstPageEdgeYield: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ uiView: Probe, context: Context) {}

    final class Probe: UIView {
        private let watcher = EdgeTouchWatcher()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            watcher.view?.removeGestureRecognizer(watcher)
            guard window != nil else { return }
            var view = superview
            while let ancestor = view, !(ancestor is UIScrollView) { view = ancestor.superview }
            view?.addGestureRecognizer(watcher)
        }
    }

    /// Never recognizes and holds nothing up; turns its scroll view's pan off for a touch that
    /// begins at the window's leading edge while the scroll view is at its start.
    final class EdgeTouchWatcher: UIGestureRecognizer {
        /// About the width the system's edge recognizers answer to.
        private static let strip: CGFloat = 20

        override init(target: Any? = nil, action: Selector? = nil) {
            super.init(target: target, action: action)
            cancelsTouchesInView = false
            delaysTouchesEnded = false
        }

        private var pan: UIPanGestureRecognizer? { (view as? UIScrollView)?.panGestureRecognizer }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let scrollView = view as? UIScrollView, let touch = touches.first else { return }
            let atStart = scrollView.contentOffset.x <= -scrollView.adjustedContentInset.left + 1
            if atStart, event.allTouches?.count == 1, touch.location(in: nil).x < Self.strip {
                scrollView.panGestureRecognizer.isEnabled = false
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

        override func reset() {
            super.reset()
            pan?.isEnabled = true
        }
    }
}

/// The tree of the page showing, the conversation's outline or the changed files: beside the page
/// where there is room for it, else in the system's popover out of the button (a sheet on a phone),
/// which goes away once a row is picked.
private struct TreeButton: View {
    @Environment(AppModel.self) private var model
    @Bindable var conversation: ConversationState
    /// Nil for an issue, which has a conversation alone.
    let review: CommitsState?
    let hasRoom: Bool
    @AppStorage("showsFileTree") private var showsFiles = true
    @AppStorage("showsOutline") private var showsOutline = true

    var body: some View {
        // The tab is read when touched, not by the body, which would have the bar's item made again.
        Button("Contents", systemImage: "list.bullet.indent") {
            switch (review, model.detailTab) {
            case let (review?, .commits):
                if hasRoom { showsFiles.toggle() } else { review.showsFiles = true }
            default:
                if hasRoom { showsOutline.toggle() } else { conversation.showsOutline = true }
            }
        }
        .popover(isPresented: isPresented) {
            Group {
                if let review, review.showsFiles {
                    FileTreeView(state: review) { review.showsFiles = false }
                } else {
                    OutlineView(state: conversation) { conversation.showsOutline = false }
                }
            }
            .padding(.top, 8)
            .modifier(TreePresentation(rows: rows))
        }
    }

    /// How many the tree has, all open.
    private var rows: Int {
        if let review, review.showsFiles {
            // With the filter over them; not known while they load.
            return review.loaded.map { FileTree($0.changes, filter: "").nodes.reduce(1) { $0 + $1.count } } ?? 12
        }
        return conversation.outline.nodes.reduce(0) { $0 + $1.count }
    }

    private var isPresented: Binding<Bool> {
        Binding(
            get: { conversation.showsOutline || review?.showsFiles == true },
            set: { isPresented in
                guard !isPresented else { return }
                conversation.showsOutline = false
                review?.showsFiles = false
            }
        )
    }
}

/// A tree out in a popover is as tall as its rows, as far as the window has room (the system sees to
/// that); a sheet on a phone starts at its full height when half of that doesn't hold them. The size
/// it comes with stays while folders fold under the finger.
private struct TreePresentation: ViewModifier {
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 42
    @State private var detent: PresentationDetent
    let rows: Int

    init(rows: Int) {
        self.rows = rows
        _detent = State(initialValue: rows > 9 ? .large : .medium)
    }

    func body(content: Content) -> some View {
        content
            .frame(minWidth: 340, idealWidth: 380, minHeight: 200, idealHeight: CGFloat(rows) * max(rowHeight, 42) + 28)
            .presentationDetents([.medium, .large], selection: $detent)
            .presentationDragIndicator(.visible)
    }
}

/// The composer, folded away: a button in the bar at the pane's foot, which grows a word when a
/// draft waits behind it. A view of its own, so a draft being typed redraws only this.
private struct ComposeButton: View {
    @Environment(AppModel.self) private var model
    let item: Item
    let action: () -> Void

    var body: some View {
        if model.draft(for: item.id).isEmpty {
            Button("Comment or Review", systemImage: "square.and.pencil", action: action)
        } else {
            Button(action: action) {
                Label("Draft", systemImage: "square.and.pencil").labelStyle(.titleAndIcon)
            }
            .accessibilityLabel("Continue Draft")
        }
    }
}

/// The face of a menu in the header: what is set, on a glass capsule as tall as the round buttons.
private struct GlassMenuLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            // Three of them, the pin and a spinner are about a phone's width.
            Text(text).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondaryText)
        }
        .padding(.horizontal, 13)
        .frame(height: RoundGlassIcon.size)
        .contentShape(Capsule())
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// The face of a round glass button in the header: one size whatever the symbol, and the same
/// for a button and a menu.
private struct RoundGlassIcon: View {
    let systemName: String
    var tint: Color = .primary

    static let size: CGFloat = 34

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: Self.size, height: Self.size)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: .circle)
    }
}

/// The timeline: comment and review cards plus compact event lines, in one web page
/// (`TimelineDocument`), its outline beside it where there is room. Its options are in the header's menu.
private struct Conversation: View {
    @Environment(AppModel.self) private var model
    let item: Item
    let detail: ItemDetail
    let state: ConversationState
    let showAutomated: Bool
    @AppStorage("showsOutline") private var showsOutline = true
    @State private var width: CGFloat = 0

    private var page: WebDocument { state.page }
    /// The link last followed, if it is to this item.
    private var opened: OpenedLink? { model.openedLink.flatMap { $0.link.key == item.repoNumber ? $0 : nil } }

    var body: some View {
        let document = TimelineDocument(
            item: item, detail: detail, previousSeenAt: model.selectedItemPreviousSeenAt,
            start: model.selectedItemStart, showAutomated: showAutomated, linked: opened?.link.place, people: model
        )
        HStack(spacing: 0) {
            if showsOutline, width >= CommitsState.widthForTree {
                ScrollingTree { OutlineView(state: state, bottomRoom: $0, isColumn: true).id(item.id) }
                    .frame(width: CommitsState.treeWidth)
                    .transition(.move(edge: .leading))
            }
            WebDocumentView(document: page, key: item.id, payload: document.payload)
        }
        .slidesTree(showsOutline)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: document.outline, initial: true) { _, outline in state.outline = outline }
        .followsLink(opened, to: document.linkedPlace, detail: detail, state: state)
        .tellsInSight(state, of: item)
    }
}

/// Title, state, author and CI; the stack, labels and dates, which fold away; then the board's
/// controls. GitHub and the ••• menu are in the pane's bar.
private struct DetailHeader: View {
    @Environment(AppModel.self) private var model
    let item: Item
    /// Told how far down the header the title ends.
    let onTitleExtent: (CGFloat) -> Void
    /// The stack, labels, dates and branches: shown until folded.
    @AppStorage("detailHeaderExpanded") private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            title
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onTitleExtent($0 + 10) }
            people
            if isExpanded { more }
            controls
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var title: some View {
        // One text, so a title that wraps continues under its number.
        let text = Text(
            itemTitle: item.title, shortenedTags: false, codeFont: .system(.title3, design: .monospaced).weight(.semibold),
            tagStyle: .secondaryText
        )
        return Text("\(Text("#\(String(item.number))").foregroundStyle(.secondaryText).monospacedDigit()) \(text)")
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .font(.title3.weight(.semibold))
    }

    /// Where the co-authors' avatars don't fit (a phone), only how many there are.
    private var people: some View {
        ViewThatFits(in: .horizontal) {
            people(countsCoAuthors: false)
            people(countsCoAuthors: true)
        }
    }

    private func people(countsCoAuthors: Bool) -> some View {
        HStack(spacing: 6) {
            AvatarView(login: item.author, size: 18)
            LoginText(login: item.author)
                .lineLimit(1)
            BadgeIcons(login: item.author)
            SquashAuthorsButton(item: item, size: 18, isCount: countsCoAuthors)
            StateIconView(item: item, isMerging: item.isOpen && model.board(for: item)?.triage == .merging)
            ItemStateChip(item: item)
            if let ci = item.ci {
                Button { model.checksShownFor = item.repoNumber } label: { CISummary(ci: ci).lineLimit(1) }
                    .buttonStyle(.plain)
                    .popover(isPresented: model.checksBinding(for: item)) {
                        VStack(spacing: 0) {
                            ItemChecksView(item: item, maxHeight: 460)
                            Divider()
                            Button("Open on GitHub", systemImage: "arrow.up.right") {
                                if let url = URL(string: item.url + "/checks") { Platform.open(url) }
                            }
                            .font(.callout)
                            .padding(10)
                        }
                        .frame(minWidth: 360, idealWidth: 400)
                        .presentationDetents([.medium, .large])
                    }
            }
            Spacer(minLength: 0)
            Button {
                withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    .frame(width: 30, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondaryText)
            .accessibilityLabel(isExpanded ? "Show Less" : "Show More")
        }
        .font(.callout)
    }

    /// What folds away: dates and branches, the adoption, the stack, the labels and the board's
    /// Comment.
    @ViewBuilder private var more: some View {
        ItemDatesLine(item: item)

        AdoptionNote(item: item)

        if let ladder = model.stackLadder, ladder.rungs.contains(where: { $0.entry.number == item.number }) {
            StackPanel(item: item, ladder: ladder)
        }

        if !item.labels.isEmpty {
            FlowLayout(spacing: 4) {
                ForEach(item.labels, id: \.name) { LabelChip(name: $0.name, hex: $0.color) }
            }
        }

        if let board = model.board(for: item), !board.isArchived, let comment = board.comment, !comment.isEmpty {
            Label(comment, systemImage: "text.bubble")
                .font(.caption)
                .foregroundStyle(.secondaryText)
        }
    }

    // MARK: Controls

    /// Status, Priority and Area on one row: the first two as segments, one touch away, where they
    /// fit (an iPad), else as menus (a phone), each a glass capsule saying what is set. Area, with
    /// too many to lay out, is a menu everywhere.
    private var controls: some View {
        let onBoard = model.isOnBoard(item)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                if onBoard {
                    statusPicker(spelledOut: false).pickerStyle(.segmented).fixedSize()
                    priorityPicker(spelledOut: false).pickerStyle(.segmented).fixedSize()
                    areaMenu.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                buttons(onBoard: onBoard)
            }
            HStack(spacing: 8) {
                if onBoard {
                    Menu {
                        statusPicker(spelledOut: true).pickerStyle(.inline)
                    } label: {
                        GlassMenuLabel(text: (model.listedTriage(for: item)?.rawValue) ?? "Triage")
                    }
                    .accessibilityLabel("Status")
                    Menu {
                        priorityPicker(spelledOut: true).pickerStyle(.inline)
                    } label: {
                        GlassMenuLabel(text: model.board(for: item)?.priorityValue.map(Self.name) ?? "Priority")
                    }
                    .accessibilityLabel("Priority")
                    areaMenu
                }
                Spacer(minLength: 0)
                buttons(onBoard: onBoard)
            }
            .buttonStyle(.plain)
        }
    }

    private static func name(_ priority: Priority) -> String {
        switch priority {
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        }
    }

    /// `spelledOut`: in a menu, where there is room for words and its title says what it sets.
    private func statusPicker(spelledOut: Bool) -> some View {
        let triage = model.triage(for: item)
        return Picker("Status", selection: model.statusBinding(for: item)) {
            Text("Triage").tag(TriageStatus?.none)
            ForEach(TriageStatus.settable, id: \.self) { status in
                if spelledOut {
                    Label(status.rawValue, systemImage: status.symbol).tag(Optional(status))
                } else {
                    Text(status.rawValue).tag(Optional(status))
                }
            }
            // Merging comes with 🚀 or from Merger; shown while the item has it, never offered.
            if triage == .merging {
                Text(TriageStatus.merging.rawValue).tag(Optional(TriageStatus.merging))
            }
        }
    }

    private func priorityPicker(spelledOut: Bool) -> some View {
        Picker("Priority", selection: model.priorityBinding(for: item)) {
            ForEach(Priority.allCases, id: \.self) { Text(spelledOut ? Self.name($0) : $0.letter).tag(Optional($0)) }
            Text(spelledOut ? "None" : "–").tag(Priority?.none)
        }
    }

    private var areaMenu: some View {
        let area = model.board(for: item)?.areaValue
        return Menu {
            Picker("Area", selection: model.areaBinding(for: item)) {
                ForEach(Area.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
                Text("None").tag(Area?.none)
            }
            .pickerStyle(.inline)
        } label: {
            // Short, as in the list: the three share a phone's row with the pin.
            GlassMenuLabel(text: area.map { $0.tag ?? $0.name } ?? "Area")
        }
        .accessibilityLabel("Area")
        .accessibilityValue(area?.name ?? "None")
    }

    private func buttons(onBoard: Bool) -> some View {
        HStack(spacing: 8) {
            if model.detailState == .loading {
                ProgressView().controlSize(.small)
            }
            if onBoard {
                let isPinned = model.board(for: item)?.isPinned == true
                Button {
                    model.perform(.togglePin, on: item.id)
                } label: {
                    RoundGlassIcon(systemName: isPinned ? "pin.fill" : "pin", tint: isPinned ? .orange : .primary)
                }
                .accessibilityLabel(isPinned ? "Unpin" : "Pin")
            }
        }
        .buttonStyle(.plain)
    }
}

/// As wide as the view and far taller: clips what leaves by its sides, not by its top or foot.
private struct SideClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: -2000))
    }
}
