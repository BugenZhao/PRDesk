import SwiftUI

/// A PR's changes: everything (with GitHub's Viewed boxes), since the viewer's last review, since
/// they last looked, one commit, a stretch of commits, or a force push, picked from a list out of
/// the bar (over the diff beside the Mac's list, folded away unless asked for).
struct CommitsView: View {
    @Environment(AppModel.self) private var model
    let item: Item
    let detail: ItemDetail
    @Bindable var state: CommitsState
    /// The detail has the whole window (the Mac's focus): the commits are in a popover from the
    /// bar rather than over the diff.
    var isFocused = false
    /// The file tree's place is kept, and the tree, which takes the longest to make, comes later.
    var holdsTree = false

    @State private var showsRanges = false
    /// Whether the file tree fits beside the diff. Not the width, which would have all of this looked
    /// at again at every step of a pane's divider.
    @State private var hasRoomForTree = false
    @AppStorage("showsFileTree") private var showsTree = true
    /// The commit list's width, for whether titles' tags are shortened.
    @State private var listWidth: CGFloat = 0
    @AppStorage("wrapDiffLines") private var wrapLines = true
    @AppStorage("diffLayout") private var layout = DiffLayout.auto
    #if os(macOS)
        /// Whether the commits are listed over the diff; folded, the bar alone says what it shows.
        @AppStorage("showsCommitList") private var showsList = false
    #else
        /// Whether the bar has a phone's width, with no room for the number of files twice.
        @State private var isNarrow = false
    #endif

    private var page: WebDocument { state.page }

    private var history: CommitHistory {
        CommitHistory(
            detail: detail, viewer: model.viewer,
            previousHead: model.selectedItemPreviousSeenHead, previousSeenAt: model.selectedItemPreviousSeenAt
        )
    }

    var body: some View {
        let history = history
        let range = range(in: history)
        let merge = skippedMerge(history, range: range)
        Group {
            if detail.commits?.contains(where: { $0.parentCount == nil }) != false {
                // Cached before details had commits, or merges told apart: fetch it again.
                DelayedProgressView()
                    .task { model.loadDetail(force: true) }
            } else if history.commits.isEmpty {
                ContentUnavailableView("No Commits", systemImage: "point.3.connected.trianglepath.dotted")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Group {
                    if let merge {
                        mergeNote(merge)
                    } else {
                        diff(range)
                    }
                }
                // A note in the diff's place asks for its own height alone, and the bar and the
                // header would be centered in the window with it.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .pageBar {
                    // The bar on top, so the chevron stays where it was when the list opens.
                    toolbar(history, range: range)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                    #if os(macOS)
                        if showsList, !isFocused {
                            Divider()
                            list(history)
                                .frame(height: min(CGFloat(history.rows.count) * RowMetrics.commitRowHeight + 10, 200))
                        }
                    #endif
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= CommitsState.widthForTree } action: { hasRoomForTree = $0 }
        #if os(iOS)
            .onGeometryChange(for: Bool.self) { $0.size.width < 500 } action: { isNarrow = $0 }
        #endif
        // The range alone doesn't say it: the whole PR's stays "all" when more is pushed.
        .task(id: Shown(range: range, merge: merge?.oid, ends: range == .all ? ends : nil, refreshes: model.diffRefreshes)) {
            if merge == nil { await load(range) }
        }
        // The marks come on their own, so the diff doesn't wait for them; again after each push.
        .onChange(of: "\(item.id)-\(item.updatedAt.timeIntervalSince1970)", initial: true) { state.loadMarks(of: item, model: model) }
        .onChange(of: wrapLines, initial: true) { page.setting("wrap", "PRDesk.setWrap(\(wrapLines))") }
        .onChange(of: layout, initial: true) { page.setting("layout", "PRDesk.setDiffMode('\(layout.rawValue)')") }
        .onChange(of: isFocused, initial: true) { page.setting("startFolded", "PRDesk.setStartFolded(\(!isFocused))") }
        .onChange(of: model.viewedFiles[item.id], initial: true) { sendViewed() }
        .onChange(of: item.id, initial: true) {
            page.fileReached = { [state] key, path in
                if key.hasPrefix(state.itemID + "#"), state.currentFile != path { state.currentFile = path }
            }
            #if os(macOS)
                page.openInZed = { [model, state, item] path, line in model.openInZed(item, at: state.place(path: path, line: line)) }
            #endif
            page.setFileViewed = { [model, itemID = item.id] path, viewed in model.setFileViewed(viewed, path: path, in: itemID) }
        }
        .onChange(of: model.openedLink, initial: true) { _, opened in follow(opened, history) }
    }

    /// What the diff is loaded for, again when any of it changes.
    private struct Shown: Hashable {
        var range: CommitRange
        var merge: String?
        var ends: AppModel.DiffEnds?
        var refreshes: Int
    }

    private var ends: AppModel.DiffEnds {
        AppModel.DiffEnds(base: detail.baseRef, head: detail.commits?.last?.oid ?? item.headCommit)
    }

    /// The page's key for the whole PR's diff, the one the Viewed boxes go on: GitHub keeps them
    /// for the PR's files as a whole, which a commit's or a stretch's diff isn't.
    private var allKey: String { "\(item.id)#\(CommitRange.all.key)" }

    /// The item's Viewed marks, for the page to show on the files' headers of the whole diff.
    private func sendViewed() {
        let states = model.viewedFiles[item.id]?.mapValues(\.rawValue)
        let key = WebDocument.jsonLiteral(allKey) ?? "null"
        let json = states.flatMap { WebDocument.jsonLiteral($0) } ?? "null"
        page.setting("viewed", "PRDesk.setViewedFiles(\(key), \(json))")
    }

    /// A merge selected alone, whose diff (everything it brought in, often thousands of files)
    /// isn't loaded unless asked for.
    private func skippedMerge(_ history: CommitHistory, range: CommitRange) -> PRCommit? {
        guard case let .commit(sha) = range, let commit = history.commit(matching: sha),
              commit.isMerge, !state.shownMerges.contains(commit.oid) else { return nil }
        return commit
    }

    private func mergeNote(_ commit: PRCommit) -> some View {
        ContentUnavailableView {
            Label("Merge Commit", systemImage: "arrow.triangle.merge")
        } description: {
            Text("It brings in another branch, usually the base, so its diff can run to thousands of files. It isn't loaded.")
        } actions: {
            Button("Show Diff Anyway") { state.shownMerges.insert(commit.oid) }
            Button("Open on GitHub") {
                if let url = URL(string: "\(item.url)/commits/\(commit.oid)") { Platform.open(url) }
            }
        }
    }

    private func range(in history: CommitHistory) -> CommitRange {
        if !state.selection.isEmpty, let range = history.range(selecting: state.selection) { return range }
        return state.linkedRange ?? history.range(state.preset ?? .all) ?? .all
    }

    /// Shows the changes a link names, and goes to the file and the lines it leads to.
    private func follow(_ opened: OpenedLink?, _ history: CommitHistory) {
        guard let opened, [.commits, .files].contains(opened.link.page), opened.link.key == item.repoNumber,
              opened.id != state.followedLink else { return }
        state.followedLink = opened.id
        state.show(history.pick(opened.link.changes, baseRef: detail.baseRef ?? "main"))
        guard let file = opened.link.file else { return }
        var place: [String: Any] = ["file": file.hash]
        for (name, line) in [("from", file.from), ("to", file.to)] {
            if let line { place[name] = ["old": line.isOld, "number": line.number] }
        }
        page.reveal(place, key: "\(item.id)#\(range(in: history).key)")
    }

    // MARK: List

    #if os(macOS)
        private func list(_ history: CommitHistory) -> some View {
            List(selection: $state.selection) {
                ForEach(history.rows) { row in
                    rowView(row)
                        .selectionDisabled(!isSelectable(row))
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 22)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listWidth = $0 }
        }

        @ViewBuilder
        private func rowView(_ row: CommitHistory.Row) -> some View {
            switch row {
            case let .commit(commit, isNew):
                CommitRow(commit: commit, isNew: isNew, shortensTags: shortensTags, pullURL: item.url)
            case let .push(push):
                PushRow(push: push)
            }
        }

        /// A force push whose ends aren't known has nothing to compare.
        private func isSelectable(_ row: CommitHistory.Row) -> Bool {
            if case let .push(push) = row { return push.before != nil && push.after != nil }
            return true
        }
    #else
        /// No selection without edit mode here: a tap picks one commit (again to go back to the
        /// preset), and its menu extends the selection to it or picks a force push folded
        /// into it. The menu shows the commit's whole message above it, what the pointer's
        /// tooltip shows on the Mac.
        private func compactRows(_ history: CommitHistory) -> some View {
            let picked = pickedCommits(history)
            return ForEach(history.compactRows) { row in
                compactRowView(row, picked: picked)
                    .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                    .listRowBackground(rowBackground(row, picked: picked))
            }
        }

        /// The commits of the stretch picked, those between its ends too.
        private func pickedCommits(_ history: CommitHistory) -> Set<String> {
            let indices = history.commits.indices.filter { state.selection.contains(history.commits[$0].oid) }
            guard let low = indices.first, let high = indices.last else { return [] }
            return Set(history.commits[low ... high].map(\.oid))
        }

        @ViewBuilder
        private func compactRowView(_ row: CommitHistory.CompactRow, picked: Set<String>) -> some View {
            let selectPush: (CommitHistory.Push) -> Void = { state.selection = [CommitHistory.Row.pushPrefix + $0.id] }
            if let commit = row.commit {
                let canExtend = !picked.isEmpty && !picked.contains(commit.oid)
                CommitRow(
                    commit: commit, isNew: row.isNew, shortensTags: shortensTags, pullURL: item.url,
                    pushes: row.pushes,
                    select: { state.selection = state.selection == [commit.oid] ? [] : [commit.oid] },
                    selectPush: selectPush,
                    extend: canExtend ? { state.selection.insert(commit.oid) } : nil
                )
            } else {
                EarlierPushesRow(pushes: row.pushes, select: selectPush)
            }
        }

        /// A chosen commit in the accent's tint; a row holding the chosen force push in orange.
        private func rowBackground(_ row: CommitHistory.CompactRow, picked: Set<String>) -> Color? {
            if let commit = row.commit, picked.contains(commit.oid) { return Color.accentColor.opacity(0.18) }
            if row.pushes.contains(where: { state.selection.contains(CommitHistory.Row.pushPrefix + $0.id) }) {
                return Color.orange.opacity(0.15)
            }
            return nil
        }
    #endif

    /// Whether every headline's tags are shortened: when any row's wouldn't fit with them in full,
    /// as the stack does, so a tag reads the same in every row.
    private var shortensTags: Bool {
        guard listWidth > 0 else { return false }
        let body = PlatformFont.preferredFont(forTextStyle: CommitRow.textStyle)
        let mono = PlatformFont.monospacedSystemFont(ofSize: body.pointSize, weight: .regular)
        let caption = PlatformFont.preferredFont(forTextStyle: CommitRow.badgeStyle)
        let caption2 = PlatformFont.preferredFont(forTextStyle: .caption2)
        let digits = PlatformFont.monospacedDigitSystemFont(ofSize: body.pointSize, weight: .regular)
        func measure(_ text: String, _ font: PlatformFont) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }
        func needed(_ commit: PRCommit, isNew: Bool, pushes: Int) -> CGFloat {
            let title = TitleMarkup.pieces(commit.messageTitle).reduce(0) { $0 + measure($1.text, $1.isCode ? mono : body) }
            // The row's insets, then CI dot, avatar, title, co-authors, "new", pushes and age with
            // their gaps.
            var needed = 2 * 12 + 7 + 6 + 16 + 6 + title + 4 + measure(commit.committedAt.compactAge(), digits)
            #if os(macOS)
                needed += measure(commit.shortOid, mono) + 6
            #else
                // The list's own margins, outside its rows (16 on a phone, 20 on an iPad).
                needed += 2 * 20
            #endif
            let coAuthors = CoAuthorStack.width(for: commit.coAuthors ?? []) { measure($0, caption2) }
            if coAuthors > 0 { needed += coAuthors + 6 }
            if isNew { needed += measure("new", caption) + 10 + 6 }
            if pushes > 0 { needed += measure(pushes > 1 ? "\(pushes)" : "", caption) + body.pointSize + 6 }
            return needed
        }
        #if os(macOS)
            return history.rows.contains { row in
                guard case let .commit(commit, isNew) = row else { return false }
                return needed(commit, isNew: isNew, pushes: 0) > listWidth
            }
        #else
            return history.compactRows.contains { row in
                guard let commit = row.commit else { return false }
                return needed(commit, isNew: row.isNew, pushes: row.pushes.count) > listWidth
            }
        #endif
    }

    // MARK: Toolbar

    private func toolbar(_ history: CommitHistory, range: CommitRange) -> some View {
        HStack(spacing: 6) {
            #if os(macOS)
                treeButton
                if isFocused {
                    rangeButton(history, range: range)
                } else {
                    listToggle(history)
                    presetMenu(history, range: range)
                }
            #else
                rangeButton(history, range: range)
            #endif

            if history.isRewritten(range) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .help("Force-pushed since: a rebase onto the base branch shows up here too")
            }
            if skippedMerge(history, range: range) == nil, let loaded = state.loaded, loaded.range == range {
                let viewed = range == .all ? model.viewedFiles[item.id] : nil
                if showsFileCount(besides: viewed) {
                    Text("\(loaded.files.count) file\(loaded.files.count == 1 ? "" : "s")")
                        .fixedSize()
                        .padding(.leading, 4)
                }
                let additions = loaded.files.reduce(0) { $0 + $1.additions }
                let deletions = loaded.files.reduce(0) { $0 + $1.deletions }
                // Without tests, as the list's sizes, all of it in the tooltip.
                Group {
                    Text(verbatim: "+\(additions - loaded.testAdditions)").foregroundStyle(Color.diffAdded)
                    Text(verbatim: "−\(deletions - loaded.testDeletions)").foregroundStyle(Color.diffRemoved)
                }
                .fixedSize()
                .help(loaded.testAdditions + loaded.testDeletions > 0 ? "+\(additions) −\(deletions) with tests" : "")
                if let viewed {
                    let count = loaded.files.count { viewed[$0.filename] == .viewed }
                    Text("\(count) / \(loaded.files.count) viewed")
                        .fixedSize()
                        .foregroundStyle(.secondaryText)
                        .padding(.leading, 4)
                }
            }
            Spacer(minLength: 0)
            DiffOptions(wrapLines: $wrapLines, layout: $layout, page: page)
        }
        .lineLimit(1)
        .font(.caption.monospacedDigit())
        .controlSize(.small)
    }

    /// Not in a phone's width beside "5 / 14 viewed", which says it as well.
    private func showsFileCount(besides viewed: [String: FileViewedState]?) -> Bool {
        #if os(iOS)
            viewed == nil || !isNarrow
        #else
            true
        #endif
    }

    #if os(macOS)
        /// The file tree, beside the diff where there is room, else in a popover. (On iOS it is in
        /// the bar at the pane's foot, as this one leaves with the page.)
        private var treeButton: some View {
            Button {
                if hasRoomForTree { showsTree.toggle() } else { state.showsFiles.toggle() }
            } label: {
                Image(systemName: "sidebar.left")
                    .foregroundStyle(hasRoomForTree && showsTree ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondaryText))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .help(hasRoomForTree && showsTree ? "Hide the file tree" : "Show the file tree")
            .accessibilityLabel("Files")
            .popover(isPresented: $state.showsFiles, arrowEdge: .bottom) {
                FileTreeView(state: state) { state.showsFiles = false }
                    .frame(width: 340, height: 440)
            }
        }

        /// Lists the commits over the diff, or folds them away.
        private func listToggle(_ history: CommitHistory) -> some View {
            Button {
                withAnimation(.snappy(duration: 0.2)) { showsList.toggle() }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(showsList ? 90 : 0))
                    Text(Self.count(history.commits.count, "commit"))
                        .fixedSize()
                }
                .foregroundStyle(.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showsList ? "Hide the commits" : "Show the commits")
        }

        private func presetMenu(_ history: CommitHistory, range: CommitRange) -> some View {
            Menu {
                ForEach(CommitHistory.Preset.allCases, id: \.self) { option in
                    Button(option.title) {
                        state.show(option)
                    }
                    .disabled(history.range(option) == nil)
                }
            } label: {
                title(history, range: range)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    #endif

    /// With the Mac's focus on, and on iOS: what the diff shows, with the presets and the commits to
    /// pick from in a popover (a sheet on a phone), so the diff has the height.
    private func rangeButton(_ history: CommitHistory, range: CommitRange) -> some View {
        Button { showsRanges.toggle() } label: {
            HStack(spacing: 4) {
                title(history, range: range).foregroundStyle(rangeStyle)
                if state.selection.isEmpty { commitCount(history) }
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.tertiaryText)
            }
            #if os(macOS)
                .fixedSize()
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Choose which commits' changes to show")
        .popover(isPresented: $showsRanges, arrowEdge: Self.pickerArrowEdge) { rangePicker(history) }
    }

    /// Below the bar on both, where the room is: the Mac names the button's edge, iOS the popover's.
    private static var pickerArrowEdge: Edge {
        #if os(macOS)
            .bottom
        #else
            .top
        #endif
    }

    /// Beside the range's name; on a phone it gives way to a big diff's numbers, all or nothing.
    @ViewBuilder
    private func commitCount(_ history: CommitHistory) -> some View {
        let text = Text("· \(Self.count(history.commits.count, "commit"))").foregroundStyle(.secondaryText)
        #if os(macOS)
            text
        #else
            ViewThatFits(in: .horizontal) {
                text.fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
        #endif
    }

    /// In the accent's color while the diff shows less than all of the PR.
    private var rangeStyle: AnyShapeStyle {
        #if os(iOS)
            if !isChosen(.all) { return AnyShapeStyle(.tint) }
        #endif
        return AnyShapeStyle(.primary)
    }

    /// Whether the diff shows this preset, rather than what was picked of the commits or a link's.
    private func isChosen(_ preset: CommitHistory.Preset) -> Bool {
        state.selection.isEmpty && state.linkedRange == nil && (state.preset ?? .all) == preset
    }

    #if os(iOS)
        /// One list of the presets and the commits, as tall as its rows as far as there is room (the
        /// system sees to that), or a sheet that starts at half a phone's height. A pick puts it away.
        private func rangePicker(_ history: CommitHistory) -> some View {
            List {
                Section {
                    ForEach(CommitHistory.Preset.allCases, id: \.self) { option in
                        Button {
                            state.show(option)
                            showsRanges = false
                        } label: {
                            HStack {
                                Text(option.title)
                                    .foregroundStyle(history.range(option) == nil ? .tertiaryText : AnyShapeStyle(Color.primary))
                                Spacer(minLength: 8)
                                if isChosen(option) { Image(systemName: "checkmark").fontWeight(.semibold) }
                            }
                        }
                        .disabled(history.range(option) == nil)
                        .accessibilityAddTraits(isChosen(option) ? .isSelected : [])
                        .listRowInsets(.vertical, 0)
                    }
                }
                Section(Self.count(history.commits.count, "Commit")) { compactRows(history) }
            }
            // Not the bar's caption, which what comes out of it takes on.
            .font(.subheadline)
            // Closer than the system's rows, which are for a few choices in larger type.
            .environment(\.defaultMinListRowHeight, RowMetrics.commitRowHeight)
            .listSectionSpacing(.compact)
            .contentMargins(.vertical, 16, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listWidth = $0 }
            .onChange(of: state.selection) { showsRanges = false }
            .frame(
                minWidth: 340, idealWidth: 560,
                minHeight: 200, idealHeight: CGFloat(history.compactRows.count + CommitHistory.Preset.allCases.count) * RowMetrics.commitRowHeight + 76
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    #else
        private func rangePicker(_ history: CommitHistory) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(CommitHistory.Preset.allCases, id: \.self) { option in
                        Button {
                            state.show(option)
                            showsRanges = false
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark").opacity(isChosen(option) ? 1 : 0)
                                Text(option.title)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(history.range(option) == nil)
                    }
                }
                .padding(12)
                Divider()
                // Stays open: a stretch of commits takes more than one click.
                list(history)
                    .frame(height: min(CGFloat(history.rows.count) * RowMetrics.commitRowHeight + 10, 360))
            }
            .font(.callout)
            .frame(width: 520)
        }
    #endif

    private static func count(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    /// What the diff shows: the preset, or what the selection covers.
    private func title(_ history: CommitHistory, range: CommitRange) -> Text {
        func sha(_ text: some StringProtocol) -> Text { Text(verbatim: String(text)).monospaced() }
        guard !state.selection.isEmpty || state.linkedRange != nil else { return Text((state.preset ?? .all).title) }
        switch range {
        case let .commit(oid):
            #if os(iOS)
                // By its headline, as the list has it.
                if let commit = history.commit(matching: oid) {
                    return Text(verbatim: String(TitlePrefix.split(commit.messageTitle).rest.replacing("`", with: "")))
                }
            #endif
            return Text("Commit \(sha(history.commit(matching: oid)?.shortOid ?? String(oid.prefix(7))))")
        case let .compare(base, head):
            let indices = history.commits.indices.filter { state.selection.contains(history.commits[$0].oid) }
            if let low = indices.first, let high = indices.last {
                return Text("\(high - low + 1) of \(Self.count(history.commits.count, "commit"))")
            }
            if state.linkedRange != nil {
                // Up to a commit, from the branch the PR is to; or between two.
                guard base.wholeMatch(of: /[0-9a-f]{7,40}/) != nil else { return Text("Up to \(sha(head.prefix(7)))") }
                return Text("\(sha(base.prefix(7))) → \(sha(head.prefix(7)))")
            }
            return Text("Force push \(sha(base.prefix(7))) → \(sha(head.prefix(7)))")
        case .all:
            return Text(CommitHistory.Preset.all.title)
        }
    }

    // MARK: Diff

    @ViewBuilder
    private func diff(_ range: CommitRange) -> some View {
        if let loaded = state.loaded, loaded.range == range {
            if loaded.files.isEmpty {
                ContentUnavailableView("No Changes", systemImage: "doc")
            } else {
                HStack(spacing: 0) {
                    if showsTree, hasRoomForTree { treeColumn }
                    WebDocumentView(document: page, key: "\(item.id)#\(range.key)", payload: loaded.payload)
                }
                .slidesTree(showsTree)
            }
        } else if let error = state.error {
            ContentUnavailableView {
                Label("Couldn't load changes", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Retry") { Task { await load(range) } }
            }
        } else {
            DelayedProgressView()
        }
    }

    /// The commit a range's files are as of, the new side of its diff.
    private func head(of range: CommitRange) -> String? {
        switch range {
        case .all: ends.head
        case let .commit(sha): sha
        case let .compare(_, head): head
        }
    }

    /// The file tree beside the diff.
    @ViewBuilder private var treeColumn: some View {
        #if os(macOS)
            HStack(spacing: 0) {
                Group {
                    if holdsTree { Color.clear } else { FileTreeView(state: state) }
                }
                .frame(width: CommitsState.treeWidth)
                Divider()
            }
            .transition(.move(edge: .leading))
        #else
            ScrollingTree { FileTreeView(state: state, bottomRoom: $0, isColumn: true) }
                .frame(width: CommitsState.treeWidth)
                .transition(.move(edge: .leading))
        #endif
    }

    private func load(_ range: CommitRange) async {
        state.error = nil
        let item = item
        do {
            let files = try await model.files(for: item, in: range, at: ends)
            let filesURL = switch range {
            case .all: "\(item.url)/files"
            case let .commit(sha): "\(item.url)/commits/\(sha)"
            case let .compare(base, head): "\(item.url)/files/\(base)..\(head)"
            }
            let rendered = await FilesDocument.payload(
                files, key: "\(item.id)#\(range.key)", pullURL: item.url,
                source: range.source(of: "\(item.repo)#\(item.number)", head: ends.head),
                filesURL: filesURL
            )
            guard !Task.isCancelled else { return }
            let head = head(of: range)
            page.loadFileText = { [model, repo = item.repo] path in
                guard let head else { return nil }
                return await model.fileText(repo: repo, path: path, at: head)
            }
            state.loaded = CommitsState.Loaded(
                range: range, files: files, changes: rendered.changes, payload: rendered.payload,
                testAdditions: rendered.testAdditions, testDeletions: rendered.testDeletions,
                head: head, filesURL: filesURL
            )
        } catch {
            guard !Task.isCancelled else { return }
            state.error = error.localizedDescription
        }
    }
}

private struct CommitRow: View {
    let commit: PRCommit
    let isNew: Bool
    let shortensTags: Bool
    let pullURL: String
    /// The force pushes folded into the row (iOS lists them in the commit's menu, not as rows).
    var pushes: [CommitHistory.Push] = []
    var select: () -> Void = {}
    var selectPush: ((CommitHistory.Push) -> Void)?
    var extend: (() -> Void)?

    /// The Mac's rows are a size up from the diff's file headers below, as its list rows are; iOS's
    /// are close, so in small type.
    #if os(macOS)
        static let font = Font.callout
        static let textStyle = PlatformFont.TextStyle.callout
        static let badgeFont = Font.caption
        static let badgeStyle = PlatformFont.TextStyle.caption1
    #else
        static let font = Font.footnote
        static let textStyle = PlatformFont.TextStyle.footnote
        static let badgeFont = Font.caption2
        static let badgeStyle = PlatformFont.TextStyle.caption2
    #endif

    var body: some View {
        #if os(macOS)
            line
                .help("\(commit.tooltipMessage())\n\n\(byline)")
                .contextMenu { menu }
        #else
            Button(action: select) { line }
                .contextMenu { menu } preview: {
                    CommitMessageCard(commit: commit)
                }
        #endif
    }

    #if os(macOS)
        /// Who made it and how big it is, under the message in the tooltip.
        private var byline: String {
            "\(commit.shortOid) · \(commit.authorName ?? commit.author ?? "Unknown") · +\(commit.additions) −\(commit.deletions)"
        }
    #endif

    @ViewBuilder
    private var menu: some View {
        if let extend { Button("Extend Selection to Here", systemImage: "arrow.up.and.down", action: extend) }
        if let selectPush, !pushes.isEmpty {
            Section { PushButtons(pushes: pushes, select: selectPush) }
        }
        Button("Open on GitHub", systemImage: "safari") {
            if let url = URL(string: "\(pullURL)/commits/\(commit.oid)") { Platform.open(url) }
        }
        Button("Copy SHA", systemImage: "doc.on.doc") { Platform.copy(commit.oid) }
        if commit.message != nil {
            Button("Copy Message", systemImage: "text.quote") { Platform.copy(commit.message ?? "") }
        }
    }

    private var line: some View {
        HStack(spacing: 6) {
            if commit.isMerge {
                Image(systemName: "arrow.triangle.merge")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondaryText)
                    .frame(width: 7, height: 7)
            } else {
                Circle()
                    .fill(ciColor)
                    .frame(width: 7, height: 7)
            }
            AvatarView(login: commit.author, size: 16)
            // Not on iOS: it says little beside the headline, which wants the room. The menu copies it.
            #if os(macOS)
                Text(commit.shortOid)
                    .font(Self.font.monospaced())
                    .foregroundStyle(.secondaryText)
            #endif
            // Merges in gray: they are rarely what a review is about.
            Text(itemTitle: commit.messageTitle, shortenedTags: shortensTags)
                .foregroundStyle(commit.isMerge ? .secondaryText : AnyShapeStyle(Color.primary))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            CoAuthorStack(people: commit.coAuthors ?? [])
            if !pushes.isEmpty {
                HStack(spacing: 1) {
                    Image(systemName: "arrow.triangle.branch")
                    if pushes.count > 1 { Text("\(pushes.count)").font(Self.badgeFont.monospacedDigit()) }
                }
                .foregroundStyle(.orange)
                .accessibilityLabel(pushes.count == 1 ? "Force-pushed" : "Force-pushed \(pushes.count) times")
            }
            if isNew {
                Text("new")
                    .font(Self.badgeFont)
                    .foregroundStyle(.tint)
                    .padding(.horizontal, 5)
                    .background(.tint.opacity(0.15), in: .capsule)
            }
            Text(commit.committedAt.compactAge())
                .foregroundStyle(.secondaryText)
                .monospacedDigit()
        }
        .font(Self.font)
        #if os(iOS)
            // Not the button's tint, which a missing avatar's circle took on.
            .foregroundStyle(Color.primary)
        #endif
    }

    private var ciColor: Color {
        switch commit.ciState {
        case "SUCCESS": .green
        case "FAILURE", "ERROR": .red
        case "PENDING", "EXPECTED": .yellow
        default: .clear
        }
    }
}

/// A button for each force push whose ends are known, to see what it changed.
private struct PushButtons: View {
    let pushes: [CommitHistory.Push]
    let select: (CommitHistory.Push) -> Void

    var body: some View {
        ForEach(pushes) { push in
            if let before = push.before, let after = push.after {
                Button { select(push) } label: {
                    Label("Force Push \(before.prefix(7)) → \(after.prefix(7))", systemImage: "arrow.triangle.branch")
                    Text("\(push.actor ?? "Someone"), \(push.at.compactAge())")
                }
            }
        }
    }
}

#if os(iOS)
    /// The force pushes older than every commit listed (heads a rebase has rewritten since), as one
    /// row whose menu picks one.
    private struct EarlierPushesRow: View {
        let pushes: [CommitHistory.Push]
        let select: (CommitHistory.Push) -> Void

        var body: some View {
            Menu {
                PushButtons(pushes: pushes, select: select)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .frame(width: 7 + 6 + 16)
                    Text(pushes.count == 1 ? "1 earlier force push" : "\(pushes.count) earlier force pushes")
                    Spacer(minLength: 4)
                    if let last = pushes.last, let first = pushes.first {
                        Text(first.at.compactAge() == last.at.compactAge()
                            ? first.at.compactAge() : "\(first.at.compactAge())–\(last.at.compactAge())")
                            .monospacedDigit()
                    }
                }
                .font(CommitRow.font)
                .foregroundStyle(.orange)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// A commit's whole message, over its row's menu: who made it, the headline, who with, and the body
    /// (its paragraphs reflowed), cut short where the room ends.
    private struct CommitMessageCard: View {
        let commit: PRCommit

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                // The name gives way to the numbers, which a long bot's name cut off.
                HStack(spacing: 6) {
                    AvatarView(login: commit.author, size: 20)
                    Text(commit.shortOid).monospaced()
                    Text("·")
                    Text(commit.authorName ?? commit.author ?? "Unknown")
                        .truncationMode(.middle)
                        .layoutPriority(-1)
                    Text("·")
                    Text("\(Text(verbatim: "+\(commit.additions)").foregroundStyle(Color.diffAdded)) \(Text(verbatim: "−\(commit.deletions)").foregroundStyle(Color.diffRemoved))")
                    Spacer(minLength: 4)
                    Text(commit.committedAt.compactAge())
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondaryText)
                .lineLimit(1)
                // Its tags in gray, as the rows show them.
                Text(itemTitle: commit.messageTitle, shortenedTags: false)
                    .font(.headline)
                    .lineLimit(4)
                    .layoutPriority(1)
                if let coAuthors = commit.coAuthors, !coAuthors.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(coAuthors.title)
                            .foregroundStyle(.secondaryText)
                        FlowLayout(spacing: 6) {
                            ForEach(coAuthors, id: \.self) { person in
                                HStack(spacing: 4) {
                                    if let login = person.login { AvatarView(login: login, size: 16) }
                                    Text(person.label)
                                }
                                .padding(.trailing, 4)
                            }
                        }
                    }
                    .font(.footnote)
                    .layoutPriority(1)
                }
                let body = commit.reflowedBody
                if !body.isEmpty {
                    Text(body)
                        .font(.subheadline)
                        .lineLimit(18)
                }
            }
            .padding(16)
            // The system measures the preview with no width proposed, where text is one line a
            // paragraph: the ideal width makes it wrap, so the card asks for the height it needs.
            // It is about the width the system then gives a preview (342 pt on an iPad mini):
            // measured wider, the text took more lines than it had asked room for and the last
            // ones were dropped. At most 18 lines of body, or the system shrinks a tall card to
            // fit, narrower too (it keeps the card's proportions). Flexible below that: given less
            // room than it asked for, it wraps narrower and cuts the body short rather than
            // being clipped.
            .frame(idealWidth: 340, maxWidth: 400, maxHeight: .infinity, alignment: .topLeading)
        }
    }
#endif

#if os(macOS)
    /// A force push as a row of its own: the Mac's list is close enough to spare it one.
    private struct PushRow: View {
        let push: CommitHistory.Push

        var body: some View {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch")
                    .frame(width: 7 + 6 + 16)
                Text("\(push.actor ?? "Someone") force-pushed")
                if let before = push.before, let after = push.after {
                    Text("\(before.prefix(7)) → \(after.prefix(7))")
                        .font(.callout.monospaced())
                }
                Spacer(minLength: 4)
                Text(push.at.compactAge())
                    .monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(.orange)
            .help(push.before == nil || push.after == nil ? "" : "Select to see what the push changed")
        }
    }
#endif
