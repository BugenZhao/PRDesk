import SwiftUI

/// The list side of the desk: the filter, column titles where the rows have columns, the rows in
/// their sections, and the status line underneath.
struct ListPane: View {
    @Environment(AppModel.self) private var model
    let density: RowDensity
    /// Side by side with the detail, the selected row stays marked.
    let highlightsSelection: Bool
    /// How wide a held row's preview can be (`DeskLayout.previewMaxWidth`).
    let previewMaxWidth: CGFloat
    /// How a write goes is said over the list's foot while it is choosing: the status button
    /// isn't there then, nor the detail beside it.
    let showsWrites: Bool
    /// A search takes the whole bar over the list (not on a phone, whose bar can stay).
    let searchTakesBar: Bool
    @Binding var showsSettings: Bool
    @FocusState private var isFilterFocused: Bool
    @State private var isSearching = false
    /// Where the list and, while choosing, its rows begin in the window: the column titles keep
    /// over the rows, which the system's circles push by 40 pt in a sidebar, 44 in a wider list.
    @State private var listStart: CGFloat = 0
    @State private var rowStart: CGFloat?

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if !density.usesTwoLines {
                ColumnTitles(density: density, isParity: model.mode == .parity, sort: $model.sort)
                    .padding(.leading, model.isChoosing ? max(0, (rowStart ?? listStart + 44) - listStart) : 0)
                    .background(.bar)
                    .animation(.snappy(duration: 0.25), value: model.isChoosing)
                Divider()
            }
            ItemListView(density: density, highlightsSelection: highlightsSelection, previewMaxWidth: previewMaxWidth, rowStart: $rowStart)
                .modifier(HeldWidth())
                .overlay { emptyState }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 8) {
                        WriteStatus(isShown: showsWrites && model.isChoosing)
                        if showsStrip { ChoosingStrip() }
                    }
                    .padding(.bottom, 8)
                    .padding(.horizontal, 10)
                }
                .contentMargins(.bottom, showsStrip ? 60 : 0, for: .scrollContent)
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { listStart = $0 }
        .searchable(text: $model.filterText, isPresented: $isSearching, prompt: "Filter")
        .searchFocused($isFilterFocused)
        // Return on a link, or on a `#n` nothing listed matches, opens the item (as the Mac's
        // field does) and puts the field away; on a filter it only puts the keyboard away.
        .onSubmit(of: .search) {
            if model.submitFilter() { isSearching = false } else { isFilterFocused = false }
        }
        .onChange(of: model.filterFocusRequest) {
            Task {
                await FilterField.focus()
                model.filterFocusDone()
            }
        }
        // Where the field would be a bar under the list (a phone), it is a button until used.
        .searchToolbarBehavior(.minimize)
        // A search puts the bar over the list away, which while choosing has the way out of it and
        // the count: on a phone it can stay, on an iPad the field is in its place (`ChoosingStrip`).
        .searchPresentationToolbarBehavior(model.isChoosing ? .avoidHidingContent : .automatic)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }

    private var showsStrip: Bool { searchTakesBar && isSearching && model.isChoosing }

    /// Why the list is empty, when it is: nothing synced yet, or no way to.
    @ViewBuilder private var emptyState: some View {
        if model.rows.isEmpty {
            switch model.syncState {
            case .syncing:
                ProgressView("Syncing…")
            case let .failed(message):
                syncFailure(message)
            default:
                if model.mode == .inbox, let message = model.inboxError { syncFailure(message) }
            }
        }
    }

    private func syncFailure(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Couldn't Sync", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Settings") { showsSettings = true }
            Button("Try Again") { Task { await model.sync() } }
        }
    }
}

/// The filter's field, put in front for typing by key. SwiftUI's own ways (`searchFocused`,
/// `isPresented`) do nothing while the field is a button: its search bar is in no window then, and
/// they say it is focused while the keys typed next go on as commands (Pin, Merge). The bar's search
/// controller does it.
@MainActor
private enum FilterField {
    static func focus() async {
        // Asked for while the list is away, it is on its way back (`DeskView`).
        for _ in 0 ..< 40 {
            if let search = listSearch {
                search.isActive = true
                if search.searchBar.searchTextField.becomeFirstResponder() { return }
            }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    /// The list's search controller, once the list is on screen: the window's only one.
    private static var listSearch: UISearchController? {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .lazy.compactMap(search(in:)).first
    }

    private static func search(in controller: UIViewController) -> UISearchController? {
        // Not on its way in (the detail being popped off it): what is asked of it then is undone.
        if let search = controller.navigationItem.searchController, controller.viewIfLoaded?.window != nil,
           controller.transitionCoordinator == nil { return search }
        return controller.children.lazy.compactMap(search(in:)).first
    }
}

/// The rows, grouped under headers that fold. A row selects its item, which opens it (viewed,
/// read): beside the list where there is room, pushed over it otherwise.
///
/// While choosing (`AppModel.isChoosing`) it is the system's list in edit mode, with its circles,
/// and a row is chosen or not instead. The system's own gestures come with that: two fingers over
/// the rows start choosing (and choose them), one finger down the circles chooses a run.
struct ItemListView: View {
    @Environment(AppModel.self) private var model
    let density: RowDensity
    let highlightsSelection: Bool
    let previewMaxWidth: CGFloat
    /// The filter the rows were last laid out for.
    @State private var settledFilter = ""
    /// The list (Desk, Parity, Inbox) the rows were last laid out for.
    @State private var settledMode: AppModel.ListMode?
    @State private var touches = ListTouches.Record()
    /// Where the rows begin in the window while choosing, after the system's circles.
    @Binding var rowStart: CGFloat?

    struct Group: Identifiable {
        let section: ListSection
        let count: Int
        let collapsed: Bool
        let inParity: Int
        var entries: [Entry] = []
        var id: ListSection { section }
    }

    /// An item in a section; the same item can be in several.
    struct Entry: Identifiable {
        let section: ListSection
        let row: ItemRow
        var id: String { "\(section.rawValue)/\(row.item.id)" }
        var selection: TableSelection { TableSelection(section: section, itemID: row.item.id) }
    }

    /// The model's flat rows (a header, then its items) as groups.
    private var groups: [Group] {
        var groups: [Group] = []
        for row in model.rows {
            switch row {
            case let .header(section, count, collapsed, inParity):
                groups.append(Group(section: section, count: count, collapsed: collapsed, inParity: inParity))
            case let .item(section, item):
                if !groups.isEmpty { groups[groups.count - 1].entries.append(Entry(section: section, row: item)) }
            }
        }
        return groups
    }

    var body: some View {
        let selection = highlightsSelection ? model.selection : nil
        let isParity = model.mode == .parity
        let chosenIDs = model.chosenIDs
        List(selection: chosen) {
            ForEach(groups) { group in
                Section {
                    ForEach(group.entries) { entry in
                        ItemRowButton(
                            entry: entry, density: density, isParity: isParity,
                            isSelected: selection == entry.selection, previewMaxWidth: previewMaxWidth,
                            isChosen: chosenIDs.contains(entry.row.item.id), touches: touches, rowStart: $rowStart
                        )
                        .tag(entry.selection)
                    }
                } header: {
                    SectionHeader(group: group)
                }
            }
        }
        .environment(\.editMode, editMode)
        // A list that can select takes a keyboard's focus, and its arrows walk it, which would
        // open nothing and choose nothing (see `chosen`).
        .focusable(false)
        .gesture(ListTouches(record: touches))
        // The list's own ground: a sidebar's tinted gray beside the detail, white as a page.
        .listStyle(.plain)
        .listSectionSpacing(0)
        .contentMargins(.top, 0, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 0)
        .environment(\.defaultMinListHeaderHeight, 0)
        .refreshable { await model.sync() }
        // Rows move to their new places (a Status set, a section folded), except while the
        // filter is typed (every keystroke would start another move over the last) and when
        // another list is chosen: moving one list's sections into another's left a pinned
        // header's blur (the system's own) stretched over a section's rows, until the list was
        // scrolled away.
        .animation(
            model.filterText == settledFilter && model.mode == settledMode ? .snappy(duration: 0.25) : nil,
            value: model.rows
        )
        .onChange(of: model.filterText) { settledFilter = model.filterText }
        .onChange(of: model.mode, initial: true) { settledMode = model.mode }
    }

    /// The system's, for its own ways in and out of choosing.
    private var editMode: Binding<EditMode> {
        Binding(
            get: { model.isChoosing ? .active : .inactive },
            set: { if $0.isEditing { model.startChoosing() } else { model.stopChoosing() } }
        )
    }

    private var chosen: Binding<Set<TableSelection>> {
        Binding(get: { model.chosenRows }, set: { rows in
            // The system goes into edit mode first. Out of it, a keyboard's arrows select rows
            // too, which isn't choosing them.
            guard model.isChoosing else { return }
            // And in it they take a run of rows out, or put one in place of all: too much to lose
            // by a key. What fingers choose is what counts.
            guard touches.isRecent else { return }
            model.choose(rows)
        })
    }
}

/// A section's title and count; tapping folds it. A faint fill of the system's own, over the
/// list's ground (a sidebar's glass, or white as a page), sets it apart from the rows; pinned at
/// the list's top, the list puts it in the bar's blur.
private struct SectionHeader: View {
    @Environment(AppModel.self) private var model
    let group: ItemListView.Group

    var body: some View {
        Button {
            model.toggleCollapsed(group.section)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiaryText)
                    .rotationEffect(.degrees(group.collapsed ? 0 : 90))
                    .frame(width: 14)
                Text(group.section.title)
                    .foregroundStyle(Color.primary)
                Text(String(group.count))
                    .foregroundStyle(.secondaryText)
                    .monospacedDigit()
                if group.inParity > 0 {
                    Text("+\(group.inParity) in Parity").foregroundStyle(.tertiaryText)
                }
                Spacer(minLength: 0)
            }
            .font(.footnote.weight(.semibold))
            .textCase(nil)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .contentShape(Rectangle())
            .background(Color(uiColor: .quaternarySystemFill))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets())
        .accessibilityHint(group.section.help)
    }
}

/// A row as the list places it: its background (priority, selection), the swipes and the menu.
private struct ItemRowButton: View {
    @Environment(AppModel.self) private var model
    let entry: ItemListView.Entry
    let density: RowDensity
    let isParity: Bool
    let isSelected: Bool
    let previewMaxWidth: CGFloat
    let isChosen: Bool
    let touches: ListTouches.Record
    @Binding var rowStart: CGFloat?

    var body: some View {
        let row = entry.row
        Button(action: pick) {
            ItemRowView(row: row, density: density, isParity: isParity)
                .movesWithList()
                // Inside the button: around the row, it would keep the list from seeing the
                // row's insets and tag.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { x in
                    // Any row would do; a swipe moves one only when not choosing.
                    if model.isChoosing, x != rowStart { rowStart = x }
                }
        }
        .buttonStyle(RowButtonStyle())
        .listRowInsets(EdgeInsets())
        .listRowBackground(background)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        // One thing a side, done by swiping all the way: read or unread, and the item's next
        // place on the board. The rest (Tray, Attic, the pin) is in the row's menu and the detail.
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(row.showsUnread ? "Read" : "Unread", systemImage: row.showsUnread ? "envelope.open" : "envelope.badge") {
                model.perform(.toggleRead, on: row.item.id)
            }
            .tint(.blue)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if model.isOnBoard(row.item) {
                // By the Status the item has, not the section the row is in (an item is in
                // several): onto the Desk, or off it to the Shelf. Triage is where the choice
                // between the two is made, so there the Shelf is beside the Desk.
                ForEach(Self.swipeStatuses(from: row.listedTriage), id: \.self) { status in
                    Button(status.rawValue, systemImage: status.symbol) {
                        model.perform(.triage(status), on: row.item.id)
                    }
                    .tint(status.swipeTint)
                }
            }
        }
        .contextMenu {
            Button("Select", systemImage: "checkmark.circle") {
                withAnimation { model.startChoosing([entry.selection]) }
            }
            ItemMenu(item: row.item, model: model)
        } preview: {
            ItemPreview(row: row, model: model, maxWidth: previewMaxWidth)
        }
    }

    /// Opens the item; chooses it while choosing, as a click with ⌘ or ⇧ does at any time (from
    /// the open row on, as on the Mac).
    private func pick() {
        let flags = touches.modifiers
        touches.modifiers = []
        if flags.contains(.shift) || flags.contains(.command) {
            if !model.isChoosing {
                withAnimation { model.startChoosing(isSelected ? [] : model.selection.map { [$0] } ?? []) }
            }
            if flags.contains(.shift) { model.chooseRange(to: entry.selection) } else { model.toggleChosen(entry.selection) }
        } else if model.isChoosing {
            model.toggleChosen(entry.selection)
        } else {
            // Picked while its detail is still leaving: it comes back.
            model.stayInDetail()
            model.selection = entry.selection
        }
    }

    /// Where a swipe sends an item with this Status, the full swipe's first.
    static func swipeStatuses(from status: TriageStatus?) -> [TriageStatus] {
        switch status {
        case .working: [.skipped]
        case nil: [.working, .skipped]
        case .backlog, .skipped, .muted: [.working]
        // Merger has it: a swipe would take it back from Merger.
        case .merging: []
        }
    }

    /// The open row's is the selection's alone; a chosen one's is a fainter tint over its own. The
    /// system draws a chosen row's circle for a ground of the accent color (in a list the window
    /// wide, a white disc), which without any tint left a bare check.
    private var background: some View {
        ZStack {
            if isSelected {
                Color.accentColor.opacity(0.22)
                // The priority the selection's ground hides, as a bar at the leading edge.
                if let stripe = entry.row.priority?.stripe {
                    stripe
                        .frame(width: 3)
                        .clipShape(Capsule())
                        .padding(.vertical, 3)
                        .padding(.leading, 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                entry.row.priority?.rowTint ?? Color.clear
            }
            if isChosen { Color.accentColor.opacity(0.12) }
        }
    }
}

/// Rows answer the touch at once, as a pressed cell does.
private struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.08 : 0))
    }
}

/// The columns' names over the rows, as on the Mac; tapping one sorts by it, again reverses.
private struct ColumnTitles: View {
    let density: RowDensity
    let isParity: Bool
    @Binding var sort: ItemSort
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1

    var body: some View {
        let widths = RowColumns(density: density, scale: scale)
        HStack(spacing: RowColumns.spacing) {
            Color.clear.frame(width: widths.marker, height: 1)
            HStack(spacing: 0) {
                if density.showsNumber {
                    Reveal(part: \.showsNumber, gap: RowColumns.spacing) {
                        title("#", .number, width: widths.number, alignment: .leading)
                    }
                }
                if density.showsArea, !isParity {
                    Reveal(part: \.showsArea, gap: RowColumns.spacing) {
                        title("Area", .area, width: widths.area, alignment: .leading)
                    }
                }
                title("Title", .title, width: nil, alignment: .leading)
            }
            if isParity {
                if density.showsAuthorName {
                    Reveal(part: \.showsAuthorName, floor: widths.link) { title("Link", nil, width: widths.author, alignment: .leading) }
                } else {
                    title("Link", nil, width: widths.link, alignment: .leading)
                }
            } else if density.showsAuthorName {
                // Over the picture alone there is no title.
                Reveal(part: \.showsAuthorName, floor: widths.avatar, fades: true) {
                    title("Author", .author, width: widths.author, alignment: .leading)
                }
            } else {
                Color.clear.frame(width: widths.avatar, height: 1)
            }
            title("✓", .review, width: widths.review, alignment: .center)
            title("Turn", .turn, width: widths.turn, alignment: .leading)
            HStack(spacing: 0) {
                title("CI", .ci, width: widths.ci, alignment: .center)
                if density.showsSize {
                    Reveal(part: \.showsSize, gap: RowColumns.spacing, anchor: .trailing) {
                        title("Size", .size, width: widths.size, alignment: .trailing)
                    }
                }
                if density.showsAge {
                    Reveal(part: \.showsAge, gap: RowColumns.spacing, anchor: .trailing) {
                        title("Age", .age, width: widths.updated, alignment: .trailing)
                    }
                }
            }
            // The Mac's two where both fit; else one for both: Age while sorted by it, Upd
            // otherwise.
            if density.showsAge {
                Reveal(part: \.showsAge, floor: widths.narrowUpdated, anchor: .trailing) {
                    title("Upd", .updated, width: widths.updated, alignment: .trailing)
                }
            } else if sort.key == .age {
                title("Age", .age, width: widths.updated, alignment: .trailing)
            } else {
                title("Upd", .updated, width: widths.updated, alignment: .trailing)
            }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondaryText)
        .padding(.trailing, RowColumns.trailingInset)
        .frame(height: 24)
    }

    private func title(_ text: String, _ key: ItemSort.Key?, width: CGFloat?, alignment: Alignment) -> some View {
        Button {
            guard let key else { return }
            sort = ItemSort(key: key, ascending: sort.key == key ? !sort.ascending : false)
        } label: {
            Text(text)
                .lineLimit(1)
                .fixedSize()
                // The arrow hangs beside the name, so a narrow column's name stays whole.
                .overlay(alignment: alignment == .trailing ? .leading : .trailing) {
                    if let key, sort.key == key {
                        Image(systemName: sort.ascending ? "chevron.up" : "chevron.down")
                            .font(.system(size: 7, weight: .bold))
                            .offset(x: alignment == .trailing ? -9 : 9)
                    }
                }
                .frame(width: width, alignment: alignment)
                .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: .infinity, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(key == nil)
    }
}

/// How things stand with GitHub, as one button in the bar at the list's foot: it says it at a
/// glance (the system's spinner while a sync or a write is on its way; a symbol for a write just
/// done, a failure, the budget used up), and its menu says it in words, with Sync Now.
struct SyncStatusButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Section {
                if model.requestsStopped {
                    Button("Resume GitHub Requests", systemImage: "play") { model.resumeRequests() }
                } else {
                    Button("Sync Now", systemImage: "arrow.clockwise") {
                        Task { await model.sync() }
                    }
                    .disabled(model.syncState == .syncing)
                }
            }
            // Read when the menu opens: plain lines, nothing to touch.
            Section {
                if let activity = model.activity {
                    Label(activity.text, systemImage: activity.isDone ? "checkmark.circle" : "arrow.up.circle")
                }
                Label(syncLine, systemImage: glyph.name)
                if case let .failed(message) = model.syncState {
                    Text(message)
                }
                Label(model.visibleCount == 1 ? "1 item" : "\(model.visibleCount) items", systemImage: "list.bullet")
                if let rate = model.rateLimit {
                    Label(
                        "\(rate.remaining.formatted()) of \(rate.limit.formatted()) requests left, until \(rate.resetAt.formatted(date: .omitted, time: .shortened))",
                        systemImage: "gauge.with.dots.needle.33percent"
                    )
                }
            }
            .disabled(true)
        } label: {
            // The system's spinner while something is on its way (a sync, a write), which is
            // quieter in the corner of the eye than a symbol turning, and can't be left
            // turning on the symbol that comes next (a write done during a sync had its green
            // check spin).
            if isBusy {
                ProgressView()
            } else {
                Image(systemName: glyph.name)
                    .foregroundStyle(glyph.color ?? Color.primary)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .accessibilityLabel("Sync Status")
        .accessibilityValue(model.activity?.text ?? syncLine)
    }

    private var isWriting: Bool { model.activity.map { !$0.isDone } ?? false }

    /// A write on its way, or a sync with no write just done to show first.
    private var isBusy: Bool { isWriting || model.activity == nil && model.syncState == .syncing }

    /// A write first (it is what the viewer just did), then the sync.
    private var glyph: (name: String, color: Color?) {
        if let activity = model.activity {
            return activity.isDone ? ("checkmark.circle.fill", .green) : ("arrow.up.circle", nil)
        }
        if model.requestsStopped { return ("hand.raised.fill", .red) }
        switch model.syncState {
        case .syncing: return ("arrow.triangle.2.circlepath", nil)
        case .failed: return ("exclamationmark.arrow.triangle.2.circlepath", .red)
        case .rateLimited: return ("hourglass", .orange)
        case .idle:
            // The budget nearly spent shows before it is.
            let isLow = model.rateLimit.map { $0.remaining < 500 } ?? false
            return ("arrow.triangle.2.circlepath", isLow ? .orange : nil)
        }
    }

    private var syncLine: String { model.syncLine() ?? "Not synced yet" }
}

extension Priority {
    /// The row's background, as the Mac list tints by priority: H light orange, M light yellow.
    var rowTint: Color? {
        switch self {
        case .high: Color.orange.opacity(0.16)
        case .medium: Color.yellow.opacity(0.16)
        case .low: nil
        }
    }

    /// The bar at a selected row's leading edge, where the selection hides `rowTint`.
    var stripe: Color? {
        switch self {
        case .high: .orange
        case .medium: .yellow
        case .low: nil
        }
    }
}

extension TriageStatus {
    var swipeTint: Color {
        switch self {
        case .working: .green
        case .backlog: .teal
        case .skipped: .indigo
        case .muted, .merging: .gray
        }
    }
}
