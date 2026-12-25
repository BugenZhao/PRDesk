import SwiftUI

/// The selected item: header, then Conversation / Changes. The right-hand pane, or, with the focus
/// on (`DetailFocus`), the whole window under a header of two lines.
struct DetailView: View {
    @Environment(AppModel.self) private var model
    /// The pages live as long as the window, so switching items or tabs doesn't reload them.
    let pages: DetailPages
    var isFocused = false
    /// How wide a conversation is read with the focus on; a window's width makes lines too long.
    private static let readingWidth: CGFloat = 820
    @State private var linkPopover = LinkPreviewPopover()

    typealias DetailTab = AppModel.DetailTab

    var body: some View {
        @Bindable var model = model
        return Group {
            if let item = model.selectedItem {
                VStack(spacing: 0) {
                    DetailHeader(item: item, isCompact: isFocused)
                        .padding(.horizontal, 12)
                        .padding(.vertical, isFocused ? 8 : 12)
                    Divider()
                    content(item)
                }
                .onChange(of: item.id) {
                    if item.kind == .issue { model.detailTab = .conversation }
                }
            } else {
                ContentUnavailableView("No Selection", systemImage: "sidebar.right", description: Text("Select a PR or issue."))
            }
        }
        // Start WebKit and load the page ahead of the first selection, which otherwise shows
        // nothing for a second or so.
        .onAppear {
            _ = pages.timeline.webView
            // Links to the repository's (and the parity fork's) issues and PRs open here, not in the browser.
            for page in pages.all {
                page.openLink = { [model] url in model.follow(pageLink: url) }
                page.hoverLink = { [model, linkPopover] hover in linkPopover.hover(hover, model: model) }
            }
        }
    }

    @ViewBuilder
    private func content(_ item: Item) -> some View {
        if let detail = model.detail, detail.id == item.id {
            switch model.detailTab {
            case .conversation:
                ConversationView(
                    item: item, detail: detail, previousSeenAt: model.selectedItemPreviousSeenAt, pages: pages,
                    readingWidth: isFocused ? Self.readingWidth : nil, holdsOutline: isFocused && DetailFocus.shared.isArriving
                )
            case .commits:
                CommitsView(item: item, detail: detail, state: pages.review(of: item), isFocused: isFocused, holdsTree: isFocused && DetailFocus.shared.isArriving)
                    .id(item.id)
            }
        } else if case let .failed(message) = model.detailState {
            ContentUnavailableView {
                Label("Couldn't load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Retry") { model.loadDetail(force: true) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            DelayedProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The pane's part of the window toolbar. Its own modifier, so the toolbar is only rebuilt when the
/// tabs come or go, not on every selection.
struct PaneToolbar: ViewModifier {
    @Environment(AppModel.self) private var model
    /// Whether the inspector is open and not under the focus; its items otherwise linger.
    let isShown: Bool

    func body(content: Content) -> some View {
        content.toolbar {
            if isShown {
                // The focus's button at the pane's leading end; the tabs over the pane they
                // switch, only for a PR; the detail toggle at the trailing end, the window's
                // corner, where the list has it with the pane hidden.
                ToolbarItem {
                    FocusButton()
                }
                ToolbarSpacer(.flexible)
                if model.selectionIsPullRequest {
                    ToolbarItem { DetailTabs() }
                    ToolbarSpacer(.flexible)
                }
                ToolbarItem {
                    DetailToggle()
                }
            }
        }
    }
}

/// The Conversation / Changes tabs, over the pane or in the focus's toolbar.
struct DetailTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Picker("View", selection: $model.detailTab) {
            Text("Conversation").tag(DetailView.DetailTab.conversation)
            Text("Changes").tag(DetailView.DetailTab.commits)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

/// A row that has less in it where all of it doesn't fit.
///
/// Not a `ViewThatFits`: that makes the views it tries anew whenever it is asked, which is several
/// times at every step of the pane's divider, and took longer than everything else in the pane. Here
/// the whole row is also there out of sight, for its width, which changes only with what is in it.
private struct FoldingRow<Content: View>: View {
    /// The row, folded or not.
    @ViewBuilder let content: (Bool) -> Content
    @State private var fullWidth: CGFloat = 0
    @State private var isFolded = false

    var body: some View {
        content(isFolded)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                content(false)
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fullWidth = $0 }
                    .hidden()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onGeometryChange(for: Bool.self) { [fullWidth] in $0.size.width < fullWidth - 0.5 } action: { isFolded = $0 }
    }
}

private struct DetailHeader: View {
    @Environment(AppModel.self) private var model
    let item: Item
    /// Two lines, for the focus: the title, and everything else in a row.
    let isCompact: Bool
    @State private var isSettingDraft = false
    /// The pane is too narrow for the co-authors' avatars beside the author, state and CI.
    @State private var isNarrow = false
    @State private var showsStack = false
    @State private var showsLabels = false
    /// The title being edited in place, and the item it belongs to (kept, so a rename committed
    /// as another item is selected still goes to this one).
    @State private var titleEdit: (item: Item, text: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            title
            if isCompact {
                compactRow
            } else {
                people
                    .lineLimit(1)
                    .font(.callout)
                    .onGeometryChange(for: Bool.self) { $0.size.width < 400 } action: { isNarrow = $0 }

                ItemDatesLine(item: item)

                AdoptionNote(item: item)

                if let ladder {
                    StackPanel(item: item, ladder: ladder)
                }

                if !item.labels.isEmpty {
                    labels
                }

                fittingControls
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Moving to another item (e.g. going back) while renaming renames the one being edited.
        .onChange(of: item.id) {
            commitTitleEdit()
            showsStack = false
            showsLabels = false
        }
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("#\(String(item.number))")
                .foregroundStyle(.secondary)
                .monospacedDigit()
            // No vertical fixedSize: while the window measures its minimum size it proposes a
            // tiny width, and a fixed-height title would wrap to a window-sized column.
            if titleEdit?.item.id == item.id {
                titleField
            } else {
                // SF Mono a point smaller looks the same size as the title's 15-point text.
                Text(itemTitle: item.title, shortenedTags: false, codeFont: .system(size: 14, weight: .semibold, design: .monospaced), tagStyle: .secondaryText)
                    .lineLimit(isCompact ? 1 : 3)
                    .textSelection(.enabled)
                    .help(isCompact ? compactHelp : "")
                    // Double-clicking also selects a word; the field then selects the lot.
                    .simultaneousGesture(TapGesture(count: 2).onEnded { beginTitleEdit() })
            }
        }
        .font(.title3.weight(.semibold))
    }

    /// What two lines have no room for: the whole title, the dates and the branches.
    private var compactHelp: String {
        var lines = [item.title, "Opened \(item.createdAt.compactAge()) ago, updated \(item.updatedAt.compactAge()) ago"]
        if let detail = model.detail, detail.id == item.id, let head = detail.headRef, let base = detail.baseRef {
            lines.append("\(head) → \(base)")
        }
        return lines.joined(separator: "\n")
    }

    /// The stack the item is in, if any.
    private var ladder: StackLadder? {
        model.stackLadder.flatMap { ladder in ladder.rungs.contains { $0.entry.number == item.number } ? ladder : nil }
    }

    private var labels: some View {
        FlowLayout(spacing: 4) {
            ForEach(item.labels, id: \.name) { LabelChip(name: $0.name, hex: $0.color) }
        }
    }

    /// Everything under the title in one row, the labels behind their number where they don't fit,
    /// and the controls in a row of their own where even that is too wide.
    private var compactRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                people
                compactStack
                AdoptionNote(item: item)
                HStack(spacing: 4) {
                    ForEach(item.labels, id: \.name) { LabelChip(name: $0.name, hex: $0.color) }
                }
                Spacer(minLength: 8)
                controls
            }
            HStack(spacing: 10) {
                people
                compactStack
                AdoptionNote(item: item)
                foldedLabels
                Spacer(minLength: 8)
                controls
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    people
                    compactStack
                    foldedLabels
                    Spacer(minLength: 0)
                }
                controls
            }
        }
        .lineLimit(1)
        .font(.callout)
    }

    /// Where the item is in its stack, with the stack itself in a popover.
    @ViewBuilder private var compactStack: some View {
        if let ladder, let index = ladder.rungs.firstIndex(where: { $0.entry.repo == nil && $0.entry.number == item.number }) {
            Button { showsStack.toggle() } label: {
                chip("\(index + 1) / \(ladder.rungs.count)", systemImage: "square.stack.3d.up")
            }
            .buttonStyle(.plain)
            .help("The stack this PR is in (⌥↑ ⌥↓ to move along it)")
            .popover(isPresented: $showsStack, arrowEdge: .bottom) {
                StackPanel(item: item, ladder: ladder)
                    .frame(width: 480)
                    .padding(12)
            }
        }
    }

    @ViewBuilder private var foldedLabels: some View {
        if !item.labels.isEmpty {
            Button { showsLabels.toggle() } label: { chip("\(item.labels.count)", systemImage: "tag") }
                .buttonStyle(.plain)
                .help(item.labels.map(\.name).joined(separator: ", "))
                .popover(isPresented: $showsLabels, arrowEdge: .bottom) {
                    labels
                        .frame(width: 280, alignment: .leading)
                        .padding(12)
                }
        }
    }

    /// The face of what opens a popover in the row.
    private func chip(_ text: String, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text(text).monospacedDigit()
            Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .foregroundStyle(.secondary)
        .fixedSize()
        .contentShape(Rectangle())
    }

    private var people: some View {
        HStack(spacing: 6) {
            AvatarView(login: item.author, size: 16)
            LoginText(login: item.author)
            BadgeIcons(login: item.author)
            SquashAuthorsButton(item: item, isCount: isNarrow && !isCompact)
            StateIconView(item: item, isMerging: item.isOpen && model.board(for: item)?.triage == .merging)
            ItemStateChip(item: item)
            if let ci = item.ci {
                let isShowingChecks = model.checksBinding(for: item)
                Button { isShowingChecks.wrappedValue.toggle() } label: { CISummary(ci: ci) }
                    .buttonStyle(.plain)
                    .help("Show checks")
                    .popover(isPresented: isShowingChecks, arrowEdge: .bottom) {
                        VStack(spacing: 0) {
                            ItemChecksView(item: item, maxHeight: 460)
                            Divider()
                            HStack {
                                Spacer()
                                Button("Open on GitHub", systemImage: "arrow.up.right") {
                                    if let url = URL(string: item.url + "/checks") { Platform.open(url) }
                                }
                                .buttonStyle(.link)
                                .font(.callout)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                        }
                        .frame(width: 420)
                    }
            }
            if !isCompact { Spacer(minLength: 0) }
        }
    }

    /// The title as a field in the same place and font, as renaming in Finder: Return or clicking
    /// away renames the item, Escape leaves it as it was.
    private var titleField: some View {
        RenameField(
            text: Binding(get: { titleEdit?.text ?? "" }, set: { titleEdit?.text = $0 }),
            font: .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .title3).pointSize, weight: .semibold),
            onEnd: { commit in
                if commit { commitTitleEdit() } else { titleEdit = nil }
            }
        )
    }

    private func beginTitleEdit() {
        titleEdit = (item, item.title)
    }

    private func commitTitleEdit() {
        guard let edit = titleEdit else { return }
        titleEdit = nil
        model.rename(edit.item, to: edit.text)
    }

    private var controls: some View { controls(isFolded: false) }

    /// In a pane too narrow for the whole row, what is at its end is in a menu, and the priority is
    /// its symbol: that fits the narrowest pane whatever is set.
    private var fittingControls: some View {
        FoldingRow { controls(isFolded: $0) }
    }

    private func controls(isFolded: Bool) -> some View {
        HStack(spacing: 8) {
            // Staging PRs and the viewer's own fork PRs aren't on the board (SPEC §3.2, §3.4).
            if !item.isParityStaging, !item.isOnFork { boardControls(isFolded: isFolded) }
            parkButton
            if !isCompact { Spacer(minLength: 0) }
            if isFolded {
                Menu {
                    if model.canAddToDesk(item) {
                        Button("Add to Desk", systemImage: "plus") { model.perform(.addToDesk, on: item.id) }
                        Divider()
                    }
                    SessionButton(item: item) { Label("Open Agent Session", systemImage: "terminal") }
                    Button("Refresh", systemImage: "arrow.clockwise") { model.refreshDetail() }
                        .disabled(isLoading)
                    Button("Open on GitHub", systemImage: "arrow.up.right") { model.perform(.openInBrowser, on: item.id) }
                } label: {
                    iconLabel("More", icon: .symbol("ellipsis"), isBusy: isLoading)
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
            } else {
                SessionButton(item: item) { iconLabel("Agent Session", icon: .symbol("terminal")) }
                    .menuIndicator(.visible)
                    .fixedSize()
                iconButton("Refresh", icon: .symbol("arrow.clockwise"), isBusy: isLoading) { model.refreshDetail() }
                    .disabled(isLoading)
                iconButton("Open", symbol: "arrow.up.right") { model.perform(.openInBrowser, on: item.id) }
                    .help("Open on GitHub (o)")
                // The list, whose rows have it, is out of sight.
                if isCompact {
                    ItemMenuButton { iconLabel("More", icon: .symbol("ellipsis")) }
                        .help("Everything a row's menu in the list has")
                }
            }
        }
        .controlSize(.small)
    }

    private var isLoading: Bool { model.detailState == .loading }

    /// Park / Resume on a staging PR, which the parity agent reads as "not now" (SPEC §3.2). Other
    /// PRs' Ready for Review and Convert to Draft are in the row's context menu.
    @ViewBuilder private var parkButton: some View {
        if item.isParityStaging, let toggle = item.draftToggle {
            // Icon only, like Pin; the tooltip names it.
            iconButton(toggle.title, icon: toggle.icon, isBusy: isSettingDraft) {
                let item = item
                isSettingDraft = true
                Task {
                    await model.toggleDraft(item)
                    isSettingDraft = false
                }
            }
            .disabled(isSettingDraft)
            .help(toggle.help)
        }
    }

    @ViewBuilder private func boardControls(isFolded: Bool) -> some View {
        let board = model.board(for: item)
        let triage = model.triage(for: item)
        Group {
            // Menus, not pop-ups: a pop-up is as wide as its longest option (the board's area
            // names took the row's room); a menu is as wide as what is set.
            Menu {
                Picker("Status", selection: model.statusBinding(for: item)) {
                    Text("Triage").tag(TriageStatus?.none)
                    Divider()
                    ForEach(TriageStatus.settable, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    // Merging comes with 🚀 or from Merger; shown while the item has it, never offered.
                    if triage == .merging {
                        Text(TriageStatus.merging.rawValue).tag(Optional(TriageStatus.merging)).selectionDisabled()
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(model.listedTriage(for: item)?.rawValue ?? "Triage")
            }
            .fixedSize()
            .accessibilityLabel("Status")
            .help("Status on the board (w/b/s/m)")

            Menu {
                Picker("Priority", selection: model.priorityBinding(for: item)) {
                    ForEach(Priority.allCases, id: \.self) { priority in
                        Label(priority.optionName, systemImage: priority.symbol).tag(Optional(priority))
                    }
                    Divider()
                    Text("No Priority").tag(Priority?.none)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                if let priority = board?.priorityValue {
                    if isFolded {
                        Image(systemName: priority.symbol)
                    } else {
                        Label(priority.optionName, systemImage: priority.symbol)
                    }
                } else {
                    Text("Priority").foregroundStyle(.secondary)
                }
            }
            .fixedSize()
            .accessibilityLabel("Priority")
            .accessibilityValue(board?.priorityValue?.optionName ?? "None")
            .help("Priority on the board: \(board?.priorityValue?.optionName ?? "none") (1/2/3, 0 to clear)")

            Menu {
                Picker("Area", selection: model.areaBinding(for: item)) {
                    ForEach(Area.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
                    Divider()
                    Text("No Area").tag(Area?.none)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                if let area = board?.areaValue {
                    Text(area.tag ?? area.name)
                } else {
                    Text("Area").foregroundStyle(.secondary)
                }
            }
            .fixedSize()
            .accessibilityLabel("Area")
            .accessibilityValue(board?.areaValue?.name ?? "None")
            .help("Area on the board: \(board?.areaValue?.name ?? "none")")

            if !isFolded, model.canAddToDesk(item) {
                // Short, so that the row fits the pane at the width it comes at.
                Button("Desk", systemImage: "plus") { model.perform(.addToDesk, on: item.id) }
                    .accessibilityLabel("Add to Desk")
                    .help("Add to Desk: keep this item on the desk, in Triage (a)")
            }
            let isPinned = board?.isPinned == true
            iconButton(isPinned ? "Unpin" : "Pin", symbol: isPinned ? "pin.slash" : "pin") {
                model.perform(.togglePin, on: item.id)
            }
            .help(isPinned ? "Unpin (p)" : "Pin (p)")
        }
    }

    /// An icon-only button whose icon gets a fixed box: symbols differ in height, and the button
    /// sizes to its icon, so otherwise neighbors come out different heights.
    private func iconButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        iconButton(title, icon: .symbol(symbol), action: action)
    }

    private func iconButton(_ title: String, icon: StateIcon, isBusy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { iconLabel(title, icon: icon, isBusy: isBusy) }
    }

    /// While busy, a spinner in the icon's place, so the row is as wide as before.
    private func iconLabel(_ title: String, icon: StateIcon, isBusy: Bool = false) -> some View {
        Group {
            switch icon {
            case _ where isBusy: ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 14, height: 14)
            // The PR glyphs are drawn on a 16 px grid; scaled down they match the symbols' weight.
            case .asset: icon.image.resizable().scaledToFit().frame(width: 13, height: 13).frame(width: 14, height: 14)
            case .symbol: icon.image.frame(width: 14, height: 14)
            }
        }
        .accessibilityLabel(title)
    }
}
