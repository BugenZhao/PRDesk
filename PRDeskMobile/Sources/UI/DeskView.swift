import SwiftUI

/// The detail's web pages, kept above the panes: a layout change rebuilds the detail, and the
/// pages (their web views, scroll positions and loaded diffs) must outlive it.
@MainActor
final class DetailPages {
    let timeline = WebDocument(kind: .timeline)
    let commits = WebDocument(kind: .files)
    var all: [WebDocument] { [timeline, commits] }
}

/// The desk, always a split view: the list is the detail's sidebar, beside it or floating over
/// it, and on a phone a page the detail is pushed over (`DeskLayout`). The selection is
/// the model's, so every arrangement shows the same thing and nothing remembers which one came
/// before.
struct DeskView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.undoManager) private var undoManager
    @AppStorage(DeskLayout.showsListKey) private var showsList = true
    @AppStorage(DeskLayout.tableWideKey) private var tableWhenWide = false
    @AppStorage(DeskLayout.tableNarrowKey) private var tableWhenNarrow = false
    @AppStorage(RowLines.key) private var rowLines = RowLines.two
    /// The sidebar floating over the detail is out. Kept with the scene, so it comes back as it
    /// was when the system has put the app away and starts it again.
    @SceneStorage("showsFloatingList") private var showsFloatingList = false
    @Environment(\.scenePhase) private var scenePhase
    /// What the split view shows of its columns. The system writes it too, when the window
    /// changes (it puts a sidebar away for a narrower window, or coming out of one column), and
    /// it does so before the desk sees the window change. So it is real state that both set; a
    /// write counts as the viewer's choice only if the window stays as it is for a moment after
    /// it (`columnVisibility`), and after a change the desk puts the viewer's choice back
    /// (`settle`).
    @State private var visibility = NavigationSplitViewVisibility.all
    /// Counts the window's rearrangements, to tell whether one came after a write.
    @State private var rearrangements = 0
    /// Set for a moment to have the split view take the compact width again (`settle`).
    @State private var renewsCompact = false
    @State private var width: CGFloat = 0
    /// Where the desk begins in the window (below the status bar, on a phone).
    @State private var origin = CGPoint.zero
    /// The list's own width, which as a sidebar the split view decides, as far as the rows go by it.
    @State private var listWidth: CGFloat = 0
    /// The same as it is just now, also while the list moves between widths, and as it last was
    /// as a sidebar: read by no view, so a step passed on the way makes nothing anew.
    @State private var measured = MeasuredWidth()
    @State private var rowMove = RowMove()
    @State private var pages = DetailPages()
    @State private var showsSettings = false
    /// The menu a detail page asked for.
    @State private var pageMenu: PageMenu?

    private var layout: DeskLayout {
        DeskLayout(
            width: width, listWidth: listWidth, isCompact: sizeClass == .compact,
            prefersTable: width >= DeskLayout.wideMinWidth ? tableWhenWide : tableWhenNarrow,
            prefersTwoLines: rowLines == .two
        )
    }

    /// The ways the desk is arranged, between which the system rearranges the split view.
    private enum Arrangement: Hashable {
        case page, floating, beside
    }

    private var arrangement: Arrangement {
        let layout = layout
        return layout.isListPage ? .page : layout.listFloats ? .floating : .beside
    }

    var body: some View {
        let layout = layout
        Group {
            if layout.isMeasured {
                NavigationSplitView(columnVisibility: columnVisibility, preferredCompactColumn: compactColumn(layout)) {
                    ListPane(
                        density: rowMove.density ?? layout.density, highlightsSelection: !layout.isListPage,
                        previewMaxWidth: layout.previewMaxWidth, showsWrites: layout.isListPage || layout.listFloats,
                        searchTakesBar: !layout.isCompact, showsSettings: $showsSettings
                    )
                        .onGeometryChange(for: CGFloat.self) { RowDensity.step($0.size.width) } action: { width in
                            measured.list = width
                            guard !rowMove.isMoving else { return }
                            listWidth = width
                            if !layout.isListPage { measured.sidebar = width }
                        }
                        .navigationSplitViewColumnWidth(min: 400, ideal: 460, max: 480)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { if model.isChoosing { choosingToolbar(layout) } else { toolbar(layout) } }
                } detail: {
                    // By the window's width, not the size class, which is compact for the
                    // Full-Width List on an iPad too.
                    DetailPane(
                        pages: pages, showsLinks: !layout.isMeasured || layout.width >= 500,
                        showsWrites: !(layout.listFloats && isListShown(layout))
                    )
                }
                // The split view goes by the size class: told the width is compact, it is the
                // one column a phone has, with the list the whole window wide (the table).
                .environment(rowMove)
                .environment(\.horizontalSizeClass, layout.isTable && !renewsCompact ? .compact : sizeClass)
            } else {
                Color.clear
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
        // A page gives its point in the window; the anchor is in the desk's own space, which
        // begins below the status bar (the popover pointed that much too low).
        .popover(item: $pageMenu, attachmentAnchor: .rect(.rect((pageMenu?.anchor ?? .zero).offsetBy(dx: -origin.x, dy: -origin.y))), arrowEdge: pageMenu?.arrowEdge) { menu in
            PageMenuView(menu: menu).environment(model)
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .background(ItemHandoff())
        .background(WriteHaptics())
        .modifier(ModelAlerts())
        .modifier(ExternalLinks())
        // The filter is the list's: asked for by key while the list is away, it comes back.
        .onChange(of: model.filterFocusRequest) {
            if layout.isListPage {
                model.selection = nil
            } else {
                withAnimation { setListShown(true, layout) }
            }
        }
        // An item picked from the list floating over the detail: the list has done its part.
        .onChange(of: model.selection) {
            if layout.listFloats, model.selection != nil { showsFloatingList = false }
            showChosenColumns()
        }
        // Put away, the list is done choosing: nothing is acted on out of sight.
        .onChange(of: !layout.isListPage && !isListShown(layout)) { _, isAway in
            if isAway { model.stopChoosing() }
        }
        // The selection from last time didn't come back after all: nothing to look at.
        .onChange(of: model.awaitsRestoredSelection) { showChosenColumns() }
        // The window is arranged another way (turned, resized), or the app is back in front:
        // the system has had its say about the columns, and the viewer's choice goes back in.
        .onChange(of: arrangement, initial: true) { settle() }
        .onChange(of: scenePhase) { old, new in
            // On its way back in front: the columns as the viewer left them, before the first frame.
            if old == .background, new == .inactive { showChosenColumns() }
            if new == .active { settle() }
        }
        .focusedSceneValue(\.deskActions, DeskActions(
            toggleList: { withAnimation { setListShown(!isListShown(layout), layout) } },
            toggleTable: { setTable(!layout.isTable, layout) }
        ))
        .onChange(of: undoManager.map(ObjectIdentifier.init), initial: true) {
            if let undoManager { model.use(undoManager) }
        }
        // Where the list ended up, should that be another width than was made ready for.
        .onChange(of: rowMove.isMoving) { _, isMoving in
            if !isMoving, measured.list > 0 { listWidth = measured.list }
        }
        .onAppear {
            // Start WebKit ahead of the first selection, and open the repository's own links here.
            _ = pages.timeline.webView
            for page in pages.all {
                page.openItem = { [model] repo, number in model.openItem(repo: repo, number: number) }
                page.menuHandler = { request, point in
                    pageMenu = PageMenu(request: request, point: point, page: page)
                }
            }
            pages.timeline.toggleReaction = { [model] content, subject in model.toggleReaction(content, on: subject) }
        }
    }

    // MARK: The list as a sidebar

    /// Beside the detail the sidebar stays as the viewer left it; floating over it, it is out
    /// while asked for, and while there is nothing selected to look at instead (not while the
    /// selection from last time is on its way back, as the app starts).
    private func isListShown(_ layout: DeskLayout) -> Bool {
        layout.listFloats ? showsFloatingList || model.selection == nil && !model.awaitsRestoredSelection : showsList
    }

    private func setListShown(_ shown: Bool, _ layout: DeskLayout) {
        guard !layout.isListPage else { return }
        if layout.listFloats { showsFloatingList = shown } else { showsList = shown }
        showChosenColumns()
    }

    /// Puts the columns as the viewer chose them.
    private func showChosenColumns() {
        let layout = layout
        guard !layout.isListPage else { return }
        let chosen: NavigationSplitViewVisibility = isListShown(layout) ? .all : .detailOnly
        if visibility != chosen { visibility = chosen }
    }

    /// The split view's own button and gestures change it, and that is the viewer's choice:
    /// kept, unless the window is rearranged right after (the write was the system's, making
    /// ready for that) or the app isn't in front (the system lays the window out at other sizes
    /// for its snapshots).
    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { visibility },
            set: { shown in
                visibility = shown
                let before = rearrangements
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    let layout = layout
                    guard rearrangements == before, scenePhase == .active, visibility == shown, !layout.isListPage else { return }
                    if layout.listFloats { showsFloatingList = shown != .detailOnly } else { showsList = shown != .detailOnly }
                }
            }
        )
    }

    /// After the window was rearranged (turned, resized, back in front): once the split view
    /// has come to rest, the columns go back to what the viewer chose.
    ///
    /// As a page with nothing selected, the list should be what shows. Where the detail shows
    /// instead, the split view has lost the compact width the page asks for (seen on a device
    /// turned upright, where UIKit seems to hand the window's own width class down again): the
    /// width is taken away for a moment and given again.
    private func settle() {
        rearrangements += 1
        // In the background the system lays the window out for its snapshots; what the viewer
        // sees is put right on the way back (`scenePhase`).
        guard scenePhase != .background else { return }
        showChosenColumns()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            showChosenColumns()
            // By the split view itself: the detail's `onAppear` comes as the app starts too, with
            // the list on top, and the width renewed then is the list gone narrow and back.
            if layout.isTable, model.selection == nil, let split = UISplitViewController.desk, !split.showsListAlone {
                renewsCompact = true
                try? await Task.sleep(for: .milliseconds(60))
                renewsCompact = false
            }
        }
    }

    /// The list as a table the whole window wide, or back as the detail's sidebar: kept for this
    /// kind of width. Either way the list was asked for and is there to see: as a table it is on
    /// top (the detail is pushed over it only for a selection), as a sidebar it is out.
    private func setTable(_ isTable: Bool, _ layout: DeskLayout) {
        guard !layout.isCompact else { return }
        // The rows' steps at either end: the width is the window's as a table, as a sidebar what
        // the split view gave it last.
        let from = layout.density
        let end = isTable ? RowDensity.step(layout.width) : measured.sidebar
        ListTransition.run(rowMove, from: from, to: RowDensity(listWidth: end, prefersTwoLines: from.prefersTwoLines)) {
            listWidth = end
            if layout.isWide { tableWhenWide = isTable } else { tableWhenNarrow = isTable }
            if isTable {
                model.selection = nil
            } else {
                showsList = true
                showsFloatingList = true
            }
        }
    }

    /// In one column, the detail is on top while there is a selection; going back drops it.
    /// Only there: as a sidebar the list isn't a column to go back to, and what the split view
    /// writes then (it does, after having been one column) must not cost the selection.
    private func compactColumn(_ layout: DeskLayout) -> Binding<NavigationSplitViewColumn> {
        Binding(
            get: { model.selection == nil ? .sidebar : .detail },
            set: { if $0 == .sidebar, layout.isListPage { model.selection = nil } }
        )
    }

    /// Around the list: which list it is at its head (beside the split view's own button for
    /// putting it away), and at its foot how things stand with GitHub (a button), the filter and
    /// the desk's menu.
    @ToolbarContentBuilder
    private func toolbar(_ layout: DeskLayout) -> some ToolbarContent {
        @Bindable var model = model
        // The segments are glass themselves: no second sheet of it behind them.
        // One item, so one capsule of the bar's glass around the three lists.
        ToolbarItem(placement: .topBarLeading) {
            ListTabBar(selection: $model.mode, parityCount: model.parityWaitingCount, inboxCount: model.unreadInboxCount)
        }
        .sharedBackgroundVisibility(.hidden)
        // Where the window isn't one column already: the filter, then the list the whole window
        // wide or back beside the detail, next to the split view's own button for the sidebar
        // (the two are about where the list is). The filter is placed here by name, with a
        // spacer: left to the system it joins whatever is at the bar's end.
        if !layout.isCompact {
            DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button(
                    layout.isTable ? "List Beside the Detail" : "Full-Width List",
                    systemImage: layout.isTable ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                ) { setTable(!layout.isTable, layout) }
            }
        }
        ToolbarItem(placement: .bottomBar) { SyncStatusButton() }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        if layout.isCompact {
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.fixed, placement: .bottomBar)
        }
        ToolbarItem(placement: .bottomBar) {
            DeskMenu(
                rowLines: $rowLines, canChooseLines: layout.density.canUseOneLine,
                showsSettings: $showsSettings
            )
        }
    }

    /// While choosing: how many are chosen, where the lists are otherwise, and at the list's foot
    /// what can be done with them. The filter stays in an iPad's bar: what is chosen is often
    /// found by it.
    @ToolbarContentBuilder
    private func choosingToolbar(_ layout: DeskLayout) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { ChooseAllButton() }
        ToolbarItem(placement: .principal) { ChosenCount() }
        if !layout.isCompact {
            DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) { ChoosingDoneButton() }
        ToolbarItemGroup(placement: .bottomBar) {
            ChosenReadButton()
            ChosenPinButton()
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItemGroup(placement: .bottomBar) {
            ChosenStatusMenu()
            ChosenPriorityMenu()
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) { ChosenMoreMenu() }
    }
}

/// Widths of the list, as steps (`RowDensity.step`).
@MainActor
private final class MeasuredWidth {
    var list: CGFloat = 0
    var sidebar = RowDensity.step(460)
}

/// What the menu bar's commands ask of the desk's window, whose layout only it knows.
struct DeskActions {
    /// Shows the list as a sidebar, or puts it away.
    var toggleList: () -> Void
    /// The list as a table the whole window wide, or back as the sidebar.
    var toggleTable: () -> Void
}

extension FocusedValues {
    @Entry var deskActions: DeskActions?
}

/// Whether a row takes one line, as on the Mac, or two.
enum RowLines: Int {
    case one = 1, two = 2
    static let key = "rowLines"
}

/// The desk's own menu: how the list is shown (the rows' lines, and the order within a section,
/// which the column titles also set where rows have them), and the settings.
private struct DeskMenu: View {
    @Environment(AppModel.self) private var model
    @Binding var rowLines: RowLines
    /// The list is wide enough for rows of one line; a phone's never is, and isn't offered them.
    let canChooseLines: Bool
    @Binding var showsSettings: Bool

    private static let keys: [(ItemSort.Key, String)] = [
        (.updated, "Updated"), (.age, "Opened"), (.number, "Number"), (.title, "Title"), (.author, "Author"),
        (.priority, "Priority"), (.review, "Review"), (.turn, "Turn"), (.ci, "CI"), (.size, "Size"),
    ]

    var body: some View {
        @Bindable var model = model
        Menu("More", systemImage: "ellipsis") {
            Section {
                Button("Select", systemImage: "checkmark.circle") {
                    withAnimation { model.startChoosing() }
                }
            }
            if canChooseLines {
                Picker("Rows", selection: $rowLines) {
                    Label("Two Lines", systemImage: "rectangle.grid.1x2").tag(RowLines.two)
                    Label("One Line", systemImage: "list.dash").tag(RowLines.one)
                }
            }
            Picker("Sort By", selection: $model.sort.key) {
                ForEach(Self.keys, id: \.0) { key, name in Text(name).tag(key) }
            }
            .pickerStyle(.menu)
            Picker("Order", selection: $model.sort.ascending) {
                Label("Descending", systemImage: "arrow.down").tag(false)
                Label("Ascending", systemImage: "arrow.up").tag(true)
            }
            Section {
                Button("Settings", systemImage: "gearshape") { showsSettings = true }
            }
        }
    }
}
