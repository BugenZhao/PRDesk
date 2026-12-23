import SwiftUI

/// The changed files by folder, beside the diff or in a popover (a sheet on a phone): each with its
/// size without tests, a test in gray, and a check once viewed. The file being read is the one
/// selected; picking another goes to it.
struct FileTreeView: View {
    @Environment(AppModel.self) private var model
    @Bindable var state: CommitsState
    /// Room left under the last file, for a bar over the tree's foot.
    var bottomRoom: CGFloat = 0
    /// Beside the diff on an iPad: as dense as the diff is. In a popover or a sheet the rows have a
    /// finger's height.
    var isColumn = false
    /// Called once a file is picked, for what the tree is in to go away.
    var onPick: () -> Void = {}

    /// The row selected: the file being read, or a folder clicked.
    @State private var selection: String?
    @FocusState private var isFiltering: Bool
    #if os(iOS)
        @Environment(PageScroll.self) private var scroll: PageScroll?
    #endif

    var body: some View {
        VStack(spacing: 0) {
            filter
            Divider()
            if let loaded = state.loaded {
                let tree = FileTree(loaded.changes, filter: state.fileFilter)
                if tree.nodes.isEmpty {
                    ContentUnavailableView.search(text: state.fileFilter)
                } else {
                    list(tree, viewed: loaded.range == .all ? model.viewedFiles[state.itemID] : nil)
                }
            } else {
                DelayedProgressView()
            }
        }
        #if os(iOS)
            // The popover is on a button in a bar, whose symbols are a size larger.
            .imageScale(.medium)
            .onChange(of: isFiltering) { _, isFiltering in
                // Below the page's chrome the column is all under the keyboard: up with it, by
                // going to the file it is at.
                guard isColumn, isFiltering, let scroll, scroll.offset < scroll.chromeHeight,
                      let file = state.currentFile ?? state.loaded?.changes.first?.path else { return }
                state.openFile(file)
            }
        #endif
    }

    private var filter: some View {
        HStack(spacing: 5) {
            Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondaryText)
            TextField("Filter Files", text: $state.fileFilter)
                .focused($isFiltering)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
            #if os(iOS)
                .textInputAutocapitalization(.never)
            #endif
            if !state.fileFilter.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { state.fileFilter = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondaryText)
            }
        }
        .font(font)
        #if os(macOS)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
        #else
            .padding(.horizontal, 9)
            .frame(height: isColumn ? 30 : 36)
            .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 9, style: .continuous))
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
        #endif
    }

    private func list(_ tree: FileTree, viewed: [String: FileViewedState]?) -> some View {
        ScrollViewReader { proxy in
            rows(tree, viewed: viewed)
                .scrollContentBackground(.hidden)
                .contentMargins(.bottom, bottomRoom, for: .scrollContent)
                .onChange(of: selection) { _, selection in
                    guard let selection, selection != state.currentFile, !selection.hasSuffix("/") else { return }
                    state.openFile(selection)
                    // Or the keys for the diff would go into the field.
                    isFiltering = false
                    onPick()
                }
                .onChange(of: state.currentFile, initial: true) { _, current in
                    guard selection != current else { return }
                    selection = current
                    // As far as it takes to be in sight, and no further; for the first file the
                    // tree's own top, with the folders it is in.
                    if let current { proxy.scrollTo(current == state.loaded?.changes.first?.path ? tree.nodes.first?.id : current) }
                }
        }
    }

    #if os(macOS)
        private var font: Font { .callout }

        private func rows(_ tree: FileTree, viewed: [String: FileViewedState]?) -> some View {
            List(selection: $selection) {
                ForEach(tree.nodes) { FileTreeRow(node: $0, state: state, viewed: viewed) }
                    .background(KeyboardRefusal())
            }
            .listStyle(.sidebar)
            .environment(\.sidebarRowSize, .small)
            .font(font)
        }
    #else
        private var font: Font { isColumn ? .footnote : .subheadline }

        /// Rows of our own, to look as the Mac's sidebar does. The system's sidebar list was tried:
        /// here it has its arrows at the trailing end, large and black, and rows no less than 37 pt
        /// high, whatever `sidebarRowSize` and `defaultMinListRowHeight` say.
        private func rows(_ tree: FileTree, viewed: [String: FileViewedState]?) -> some View {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(tree.rows { state.isOpen($0) }) { row in
                        Button { pick(row.node) } label: {
                            FileTreeLabel(node: row.node, state: state, viewed: viewed, depth: row.depth, symbolWidth: isColumn ? 16 : 20)
                                .frame(minHeight: isColumn ? 30 : 42)
                        }
                        .buttonStyle(FileTreeButtonStyle(isSelected: row.id == selection))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .font(font)
            }
            .clipped()
        }

        private func pick(_ node: FileTree.Node) {
            switch node {
            case let .folder(folder): withAnimation(.snappy(duration: 0.2)) { state.toggle(folder) }
            case let .file(file):
                // The one being read already: back to its head, and the tree is done with too.
                if selection == file.path { state.openFile(file.path); onPick() } else { selection = file.path }
            }
        }
    #endif
}

#if os(iOS)
    private struct FileTreeButtonStyle: ButtonStyle {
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
#endif

#if os(macOS)
    /// Behind a row of a list, keeps the list from taking the keyboard when clicked. The keys stay
    /// with the diff (j, k), and the row selected, which only says where one is, stays gray instead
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
#endif

private extension CommitsState {
    /// What the filter found shows wherever it is.
    func isOpen(_ folder: FileTree.Folder) -> Bool {
        !foldedFolders.contains(folder.path) || !fileFilter.isEmpty
    }

    /// Not while filtering, when every folder is open: it would show only once the filter is gone.
    func toggle(_ folder: FileTree.Folder) {
        guard fileFilter.isEmpty else { return }
        if foldedFolders.remove(folder.path) == nil { foldedFolders.insert(folder.path) }
    }
}

#if os(macOS)
    private struct FileTreeRow: View {
        let node: FileTree.Node
        let state: CommitsState
        let viewed: [String: FileViewedState]?

        var body: some View {
            let label = FileTreeLabel(node: node, state: state, viewed: viewed)
            switch node {
            case let .folder(folder):
                DisclosureGroup(isExpanded: Binding(get: { state.isOpen(folder) }, set: { if $0 != state.isOpen(folder) { state.toggle(folder) } })) {
                    ForEach(folder.children) { FileTreeRow(node: $0, state: state, viewed: viewed) }
                } label: {
                    // The system's own click is on the triangle alone.
                    label
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded { state.toggle(folder) })
                }
            case let .file(file):
                label.tag(file.path)
            }
        }
    }
#endif

/// A row's own content, the same on both platforms; on iOS with the indent and the arrow, which the
/// Mac's list has itself.
private struct FileTreeLabel: View {
    let node: FileTree.Node
    let state: CommitsState
    let viewed: [String: FileViewedState]?
    var depth = 0
    var symbolWidth: CGFloat = 16

    var body: some View {
        switch node {
        case let .folder(folder):
            let isOpen = state.isOpen(folder)
            HStack(spacing: 6) {
                indent(isOpen: isOpen)
                Image(systemName: "folder").foregroundStyle(.secondaryText).frame(width: symbolWidth).accessibilityHidden(true)
                Text(folder.name)
                    .truncationMode(.head)
                    .foregroundStyle(folder.isTest ? .tertiaryText : .secondaryText)
                Spacer(minLength: 4)
                // Open, its files say it.
                if !isOpen { size(folder.additions, folder.deletions, isTest: false) }
            }
            .lineLimit(1)
            .help(folder.path)
            #if os(iOS)
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            #endif
        case let .file(file):
            let isViewed = viewed?[file.path] == .viewed
            HStack(spacing: 6) {
                indent(isOpen: nil)
                Image(systemName: Self.symbol(file)).foregroundStyle(Self.color(file)).frame(width: symbolWidth)
                    .accessibilityLabel(file.status.capitalized)
                Text(file.name)
                    .truncationMode(.middle)
                    .foregroundStyle(file.isTest ? AnyShapeStyle(.tertiaryText) : isViewed ? AnyShapeStyle(.secondaryText) : AnyShapeStyle(.primary))
                Spacer(minLength: 4)
                if file.isTest {
                    size(file.additions, file.deletions, isTest: true)
                } else {
                    size(file.productionAdditions, file.productionDeletions, isTest: false)
                }
                if viewed != nil {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondaryText)
                        .opacity(isViewed ? 1 : 0)
                        .accessibilityLabel("Viewed")
                        .accessibilityHidden(!isViewed)
                }
            }
            .lineLimit(1)
            .help(Self.help(file))
        }
    }

    /// The room for the levels above and the arrow, which a file has empty: its symbol is under
    /// those of the folders beside it.
    @ViewBuilder
    private func indent(isOpen: Bool?) -> some View {
        #if os(iOS)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondaryText)
                .rotationEffect(.degrees(isOpen == true ? 90 : 0))
                .opacity(isOpen == nil ? 0 : 1)
                .frame(width: 10)
                .padding(.leading, CGFloat(depth) * 14)
                .accessibilityHidden(true)
        #endif
    }

    /// Nothing for a side with no lines: a file only added to has no "−0" to read past.
    @ViewBuilder
    private func size(_ additions: Int, _ deletions: Int, isTest: Bool) -> some View {
        HStack(spacing: 4) {
            if additions > 0 {
                Text(verbatim: "+\(additions)").foregroundStyle(isTest ? AnyShapeStyle(.tertiaryText) : AnyShapeStyle(Color.diffAdded))
            }
            if deletions > 0 {
                Text(verbatim: "−\(deletions)").foregroundStyle(isTest ? AnyShapeStyle(.tertiaryText) : AnyShapeStyle(Color.diffRemoved))
            }
        }
        .font(.caption.monospacedDigit())
        .fixedSize()
    }

    private static func help(_ file: ChangedFile) -> String {
        var lines = [file.previousPath.map { "\($0) → \(file.path)" } ?? file.path]
        if !file.isTest, file.testAdditions + file.testDeletions > 0 {
            lines.append("+\(file.additions) −\(file.deletions) with tests")
        }
        return lines.joined(separator: "\n")
    }

    /// The diff's own symbols for what happened to a file.
    private static func symbol(_ file: ChangedFile) -> String {
        switch file.status {
        case "added": "plus.square"
        case "removed": "minus.square"
        case "renamed", "copied": "arrow.right.square"
        default: "square.and.pencil"
        }
    }

    private static func color(_ file: ChangedFile) -> AnyShapeStyle {
        if file.isTest { return AnyShapeStyle(.tertiaryText) }
        return switch file.status {
        case "added": AnyShapeStyle(.green)
        case "removed": AnyShapeStyle(.red)
        case "renamed", "copied": AnyShapeStyle(.blue)
        default: AnyShapeStyle(.orange)
        }
    }
}
