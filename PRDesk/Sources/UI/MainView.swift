import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage("showsDetail") private var showsDetail = true
    /// The window's content width, which caps the detail pane.
    @State private var width: CGFloat = 0
    /// The list's width, to keep under the focus. Not observed: the window and its toolbar would be
    /// looked at again at every step of the detail pane's divider.
    @State private var listWidth = Unobserved<CGFloat>(0)
    /// The list switcher's width, which with the list's leaves the filter its room in the toolbar.
    @State private var pickerWidth: CGFloat = 0
    @State private var hasRoomForFilter = true
    /// The detail's pages, here so that they outlive its going from beside the list to the focus.
    @State private var pages = DetailPages()

    private static let listMinWidth: CGFloat = 560
    /// The width the detail pane has at launch, and the least it may have.
    private static let detailMinWidth: CGFloat = 480
    /// The tree and a conversation about as wide as the focus reads one (`DetailView.readingWidth`).
    /// The rest of a window 2048 pt wide has every column of the list, and most titles whole.
    private static let detailWidestWidth: CGFloat = 1000

    /// The filter's width: 220 where there's room, 120 beside a wide detail pane. The toolbar
    /// neither shrinks an item nor takes a new width for one it has (it overlapped its neighbors),
    /// so there are two, each its own item. The rest of the list's toolbar is the window's buttons
    /// before the switcher, Sync after the field and the gaps between them: 180 (measured; less
    /// and the toolbar overlaps the items rather than moving one into its overflow menu).
    private var filterWidth: CGFloat { hasRoomForFilter || pickerWidth == 0 ? 220 : 120 }

    /// The widest the detail pane may get, less where that wouldn't leave the list its minimum: a fixed
    /// maximum alone lets a drag of the divider past the list's minimum widen the window instead.
    private var detailMaxWidth: CGFloat {
        guard width > 0 else { return Self.detailWidestWidth }
        return min(Self.detailWidestWidth, max(Self.detailMinWidth, width - Self.listMinWidth - 1))
    }

    private var isFocused: Bool { DetailFocus.shared.isOn }

    /// The pane beside the list: not under the focus.
    private var showsPane: Binding<Bool> {
        Binding(
            get: { showsDetail && !DetailFocus.shared.hasWindow },
            // The inspector says so itself when the focus has put it away, and may say it late: only
            // what the viewer does (the divider dragged to the edge) is the setting.
            set: { if !DetailFocus.shared.isOn, !DetailFocus.shared.hasWindow { showsDetail = $0 } }
        )
    }

    var body: some View {
        // The status bar sits under the whole split view, so neither the list nor the detail pane
        // runs beneath it.
        VStack(spacing: 0) {
            content
            StatusBar()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(ItemHandoff())
        .onOpenURL { model.openExternal($0) }
        .overlay { TestCopyFrame() }
        .navigationTitle(TestCopy.title)
    }

    private var content: some View {
        @Bindable var model = model

        return ZStack {
            // Out of sight under the focus but still there: its place, its selection and its keys.
            ItemTableView(
                rows: model.rows,
                isParity: model.mode == .parity,
                viewer: model.viewer,
                selection: $model.selection,
                sort: model.sort,
                focusRequest: model.tableFocusRequest,
                badges: { model.badges(for: $0) },
                contribution: { model.contribution(for: $0) },
                makeContextMenu: { ItemContextMenu(model: model, targets: $0) },
                badgeVersion: model.affiliationsVersion + AvatarCache.shared.version,
                onAction: { model.perform($0, on: $1) },
                onSort: { model.sort = $0 },
                onToggleSection: { model.toggleCollapsed($0) },
                onFocusFilter: { model.requestFilterFocus() },
                onToggleFocus: { if DetailFocus.shared.isOn || model.hasSelection { DetailFocus.shared.toggle() } },
                onToggleDetail: { DetailFocus.shared.togglePane() },
                onSwitchDetailTab: {
                    if model.selectionIsPullRequest { model.detailTab = model.detailTab == .commits ? .conversation : .commits }
                },
                onClearFilter: {
                    guard !model.filterText.isEmpty else { return false }
                    model.filterText = ""
                    return true
                },
                onSelectRows: { model.selectRows($0) },
                onAutoSelect: { model.autoSelect($0) },
                onOpenLink: { model.open($0) },
                onStepInStack: { model.stepInStack($0) },
                listUndoManager: model.undoManager
            )
            // As wide as it was under the focus: not laid out for a width it isn't seen at.
            .frame(width: isFocused ? listWidth.value : nil)
        }
        // The window can still get narrower than that.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(minWidth: Self.listMinWidth, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if !isFocused { listWidth.value = $0 } }
        .onGeometryChange(for: Bool.self) { [pickerWidth] in $0.size.width - pickerWidth - 180 >= 220 } action: {
            if !isFocused { hasRoomForFilter = $0 }
        }
        .inspector(isPresented: showsPane) {
            Group {
                // Made again as the focus begins to go, for it to be there when it is gone.
                if DetailFocus.shared.hasWindow { Color.clear } else { DetailView(pages: pages) }
            }
            .modifier(PaneToolbar(isShown: showsPane.wrappedValue))
            .background(DetailWidth.Anchor(range: Self.detailMinWidth ... detailMaxWidth, listMinWidth: Self.listMinWidth))
            .inspectorColumnWidth(min: Self.detailMinWidth, ideal: Self.detailMinWidth, max: detailMaxWidth)
        }
        .overlay {
            if isFocused {
                FocusStage {
                    FocusedDetail(pages: pages)
                }
                .ignoresSafeArea(edges: .top)
            }
        }
        // The toolbar's own, white, would be over the header's.
        .toolbarBackgroundVisibility(isFocused ? .hidden : .automatic, for: .windowToolbar)
        // Nothing left to focus on.
        .onChange(of: model.hasSelection) { if !model.hasSelection { DetailFocus.shared.leave() } }
        .onChange(of: isFocused) { if !isFocused { model.requestTableFocus() } }
        // The keyboard may have been in what went with the pane, a page or the composer: the next key
        // is the list's. Not while the filter is typed.
        .onChange(of: showsDetail) {
            let editor = NSApp.keyWindow?.firstResponder as? NSText
            if !showsDetail, editor?.isFieldEditor != true { model.requestTableFocus() }
        }
        .toolbar {
            if DetailFocus.shared.hasWindow {
                // Where the list's own controls were; the tabs in the window's middle.
                ToolbarItem(placement: .navigation) { FocusButton() }
                if model.selectionIsPullRequest {
                    ToolbarItem(placement: .principal) { DetailTabs() }
                }
            } else {
                // At the list's leading end, so it moves with the list rather than sitting at the
                // window's middle, which a wide detail pane takes.
                ToolbarItem(placement: .navigation) {
                    Picker("View", selection: $model.mode) {
                        Text("Dashboard").tag(AppModel.ListMode.dashboard)
                        Text(model.parityWaitingCount == 0 ? "Parity" : "Parity \(model.parityWaitingCount)").tag(AppModel.ListMode.parity)
                        Text(model.unreadInboxCount == 0 ? "Inbox" : "Inbox \(model.unreadInboxCount)").tag(AppModel.ListMode.inbox)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pickerWidth = $0 }
                }
                // The filter and the list's own action, at the right end of the list's part of the
                // toolbar rather than over the detail pane.
                ToolbarSpacer(.flexible, placement: .primaryAction)
                ToolbarItem(id: "filter\(Int(filterWidth))", placement: .primaryAction) {
                    FilterField(
                        text: $model.filterText,
                        prompt: "Filter (/)",
                        focusRequest: model.filterFocusRequest,
                        onDone: { if !model.submitFilter() { model.requestTableFocus() } },
                        width: filterWidth
                    )
                }
                // Its own capsule, so Sync doesn't read as part of the field.
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    Button("Sync Now", systemImage: "arrow.clockwise") {
                        Task { await model.sync() }
                    }
                    .help("Sync now (⌘R)")
                    .disabled(model.syncState == .syncing)
                }
                // At the window's top right corner: here with the pane hidden, over the pane shown
                // (`DetailToolbar`).
                if !showsDetail {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    ToolbarItem(placement: .primaryAction) {
                        DetailToggle()
                    }
                }
            }
        }
        // The window's name is in the Window menu and the Dock; in the toolbar it took the room
        // the list's controls need beside a wide detail pane.
        .toolbar(removing: .title)
        .modifier(ModelAlerts())
        .task {
            #if DEBUG
                // `-PRDeskAppearance dark|light` forces an appearance, for checking both without
                // changing the system setting.
                if let name = UserDefaults.standard.string(forKey: "PRDeskAppearance") {
                    NSApp.appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
                }
            #endif
            TestCopy.markIcon()
            model.placeInDiff = { [model, pages] item in
                guard model.selectedItem?.id == item.id, model.detailTab == .commits else { return nil }
                return await pages.review(of: item).placeBeingRead()
            }
            DetailFocus.shared.keyHandler = { [model, pages] in Self.takeFocusKey($0, model: model, pages: pages) }
            model.start()
        }
        .onAppear {
            // The window may be closed when the shortcut comes from Yab.
            model.showWindow = { [openWindow] in
                openWindow(id: "main")
                NSApp.activate()
            }
            GlobalHotKey.register(GlobalHotKey.showBrowserTab) { [model] in model.showBrowserTab() }
        }
    }
}

extension MainView {
    /// The focus's own keys: esc goes back to the list; j and k go from comment to comment, in
    /// Changes from file to file, and v there marks the one being read viewed and goes on to the
    /// next. The list's keep to ⇧J and ⇧K.
    private static func takeFocusKey(_ key: String, model: AppModel, pages: DetailPages) -> Bool {
        if key == "\u{1b}" {
            DetailFocus.shared.leave()
            return true
        }
        guard let item = model.selectedItem else { return false }
        guard model.detailTab == .commits, item.kind == .pullRequest else {
            guard key == "j" || key == "k" else { return false }
            pages.conversation(of: item).step(key == "j" ? 1 : -1)
            return true
        }
        let review = pages.review(of: item)
        switch key {
        case "j": review.stepFile(1)
        case "k": review.stepFile(-1)
        case "v": review.viewFileAndStep()
        default: return false
        }
        return true
    }
}

/// Something a view keeps without being updated when it changes.
private final class Unobserved<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}

/// Shows or hides the detail pane (`i`, ⌘I).
struct DetailToggle: View {
    @AppStorage("showsDetail") private var showsDetail = true

    var body: some View {
        Button("Detail", systemImage: "sidebar.right") { showsDetail.toggle() }
            .help("Show or hide the detail pane (I or ⌘I)")
    }
}

/// The window's bottom bar, as in Finder: where the list comes from on the left, item count and
/// sync state on the right.
private struct StatusBar: View {
    @Environment(AppModel.self) private var model

    static let height: CGFloat = 22

    private static let shortcuts = "j/k move · w/b/s/m desk/tray/shelf/attic · 1/2/3 priority · p pin · n read/unread · a add · d focus on detail · i show/hide detail · f conversation/changes · o open · t open session · z open in Zed"
    /// With the focus on, the keys that are its own.
    private static let focusShortcuts = "d or esc back to the list · f conversation/changes · ⇧J/⇧K next/previous item · ⌥↑/⌥↓ along the stack · j/k next/previous comment or file · v file viewed, and on to the next"
    private static let filterHelp = "Filter with text, or tokens like status:triage is:pr turn:me author:x label:x ci:fail p:h org:redhat merged:>=10 is:first"

    private static let boardURL = URL(string: "https://github.com/orgs/\(BoardQuery.owner)/projects/\(BoardQuery.number)")!

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 6) {
                TestCopyLabel()
                // The latest write while it is under way and just after; otherwise the shortcuts,
                // which give way first when the window is narrow.
                ZStack(alignment: .leading) {
                    if let activity = model.activity {
                        ActivityLine(activity: activity)
                            .id(activity.id)
                            .transition(.opacity)
                    } else {
                        Text(DetailFocus.shared.isOn ? Self.focusShortcuts : Self.shortcuts)
                            .foregroundStyle(.tertiary)
                            .truncationMode(.tail)
                            .help(DetailFocus.shared.isOn ? Self.focusShortcuts : Self.filterHelp)
                            .transition(.opacity)
                    }
                }
                .layoutPriority(-1)
                // Not the steps and seconds of one, which would fade at each change.
                .animation(.easeInOut(duration: 0.25), value: model.activity?.id)
                .animation(.easeInOut(duration: 0.25), value: model.activity?.isDone)
                Spacer(minLength: 12)
                Text([model.viewer, model.mode == .parity ? "\(Parity.repo) → \(SyncEngine.repo)" : SyncEngine.repo].compactMap(\.self).joined(separator: " · "))
                Text("·")
                Link("Board #\(BoardQuery.number)", destination: Self.boardURL)
                    .help("Open the triage board on GitHub")
                Text("·")
                Text(model.visibleCount == 1 ? "1 item" : "\(model.visibleCount) items")
                Text("·")
                SyncStatus()
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: Self.height)
        }
        .background(TestCopy.isOne ? AnyShapeStyle(TestCopy.color) : AnyShapeStyle(.bar))
        .transformEnvironment(\.colorScheme) { if TestCopy.isOne { $0 = .light } }
    }
}

/// A write in the status bar: a spinner while it is under way, a check once it is done.
private struct ActivityLine: View {
    let activity: AppModel.Activity

    var body: some View {
        HStack(spacing: 5) {
            // Spinner and check share one slot and cross-fade.
            ZStack {
                if activity.isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .transition(.opacity)
                } else {
                    ProgressView().controlSize(.mini)
                        .transition(.opacity)
                }
            }
            .frame(width: 12)
            // Dimmed by opacity rather than .secondary: hierarchical styles switch without animating.
            ActivityText(activity: activity)
                .foregroundStyle(.primary)
                .opacity(activity.isDone ? 0.6 : 1)
                .truncationMode(.tail)
        }
    }
}

private struct SyncStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            if model.requestsStopped {
                Label(model.syncLine() ?? "", systemImage: "hand.raised.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.red)
                    .help("GitHub's budget fell fast while PR Desk sent many requests, as a loop would: nothing is sent until you resume.")
                Button("Resume") { model.resumeRequests() }
                    .buttonStyle(.link)
            } else {
                switch model.syncState {
                case .syncing:
                    ProgressView().controlSize(.mini)
                    Text(model.syncLine() ?? "")
                case let .failed(message):
                    Label(model.syncLine() ?? "", systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.red)
                        .help(message)
                case .rateLimited:
                    Label(model.syncLine() ?? "", systemImage: "hourglass")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.orange)
                        .help("GitHub refused a sync for its GraphQL budget. The next one waits until then; ⌘R and what you do are still tried.")
                case .idle:
                    if model.lastSyncedAt != nil {
                        TimelineView(.periodic(from: .now, by: 5)) { context in
                            Text(model.syncLine(at: context.date) ?? "")
                        }
                    }
                }
            }
            if let rateLimit = model.rateLimit, !model.syncState.isRateLimited, !model.requestsStopped {
                Text("·")
                Text("API quota \(rateLimit.remaining.formatted()) left")
                    .foregroundStyle(rateLimit.remaining < 500 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .help("GitHub GraphQL points left this hour; resets \(rateLimit.resetAt.formatted(.relative(presentation: .named))). Below 500, syncing slows down.")
            }
        }
    }
}

/// The ground the system gives an inspector: a glass that takes on the color of the desktop. No
/// material or public style of `NSGlassEffectView` is the same, so it is a split view's inspector,
/// with nothing in it and no other pane.
struct InspectorGround: NSViewControllerRepresentable {
    func makeNSViewController(context _: Context) -> NSSplitViewController {
        let content = NSViewController()
        content.view = NSView()
        let inspector = NSSplitViewItem(inspectorWithViewController: content)
        inspector.canCollapse = false
        inspector.minimumThickness = 0
        inspector.maximumThickness = NSSplitViewItem.unspecifiedDimension
        let split = NSSplitViewController()
        split.addSplitViewItem(inspector)
        return split
    }

    func updateNSViewController(_: NSSplitViewController, context _: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController _: NSSplitViewController, context _: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
