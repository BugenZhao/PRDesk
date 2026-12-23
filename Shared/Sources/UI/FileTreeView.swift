import SwiftUI

/// The changed files by folder, beside the diff or in a popover (a sheet on a phone): each with its
/// size without tests, a test in gray, and a check once viewed. The file being read is the one
/// selected; picking another goes to it.
struct FileTreeView: View {
    @Environment(AppModel.self) private var model
    @Bindable var state: CommitsState
    /// Room left under the last file, for a bar over the tree's foot.
    var bottomRoom: CGFloat = 0
    /// Called once a file is picked, for what the tree is in to go away.
    var onPick: () -> Void = {}

    /// The row selected: the file being read, or a folder clicked.
    @State private var selection: String?
    @FocusState private var isFiltering: Bool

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
        .font(Self.font)
        .padding(.horizontal, 12)
        .padding(.vertical, Self.filterPadding)
    }

    private func list(_ tree: FileTree, viewed: [String: FileViewedState]?) -> some View {
        ScrollViewReader { proxy in
            List(selection: $selection) {
                ForEach(tree.nodes) { FileTreeRow(node: $0, state: state, viewed: viewed) }
                #if os(macOS)
                    .background(KeyboardRefusal())
                #endif
                #if os(iOS)
                    // A name in each and the indent say enough, closer together.
                    .listRowSeparator(.hidden)
                    .listRowInsets(.vertical, 6)
                #endif
            }
            #if os(macOS)
            .listStyle(.sidebar)
            .environment(\.sidebarRowSize, .small)
            #else
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 36)
            #endif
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
                // As far as it takes to be in sight, and no further.
                if let current { proxy.scrollTo(current) }
            }
        }
    }

    #if os(macOS)
        static let font = Font.callout
        private static let filterPadding: CGFloat = 5
    #else
        static let font = Font.subheadline
        private static let filterPadding: CGFloat = 10
    #endif
}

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

private struct FileTreeRow: View {
    let node: FileTree.Node
    let state: CommitsState
    let viewed: [String: FileViewedState]?

    var body: some View {
        switch node {
        case let .folder(folder):
            let isOpen = Binding(
                // What the filter found shows wherever it is.
                get: { !state.foldedFolders.contains(folder.path) || !state.fileFilter.isEmpty },
                set: { if $0 { state.foldedFolders.remove(folder.path) } else { state.foldedFolders.insert(folder.path) } }
            )
            DisclosureGroup(isExpanded: isOpen) {
                ForEach(folder.children) { FileTreeRow(node: $0, state: state, viewed: viewed) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder").foregroundStyle(.secondaryText).frame(width: 16).accessibilityHidden(true)
                    Text(folder.name)
                        .truncationMode(.head)
                        .foregroundStyle(folder.isTest ? .tertiaryText : .secondaryText)
                    Spacer(minLength: 4)
                    // Open, its files say it.
                    if !isOpen.wrappedValue { size(folder.additions, folder.deletions, isTest: false) }
                }
                .lineLimit(1)
                .font(FileTreeView.font)
                .help(folder.path)
                #if os(macOS)
                    // The system's own is on the triangle alone; on iOS the whole row folds.
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { isOpen.wrappedValue.toggle() })
                #endif
            }
        case let .file(file):
            let isViewed = viewed?[file.path] == .viewed
            HStack(spacing: 6) {
                Image(systemName: Self.symbol(file)).foregroundStyle(Self.color(file)).frame(width: 16)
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
            .font(FileTreeView.font)
            .help(Self.help(file))
            .tag(file.path)
        }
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
