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
        // By all that is in a folder, whatever the filter leaves of it.
        let viewedFolders = viewed.map { viewed in
            FileTree.viewedFolders(state.loaded?.changes ?? []) { viewed[$0.path] == .viewed }
        }
        return ScrollViewReader { proxy in
            TreeList(
                nodes: tree.nodes, selection: $selection, isColumn: isColumn,
                isOpen: state.isOpen, toggle: state.toggle, isFolder: { $0.subnodes != nil },
                // The one being read already: back to its head, and the tree is done with too.
                pickAgain: { state.openFile($0.id); onPick() }
            ) {
                FileTreeLabel(
                    node: $0, state: state, viewed: viewed, viewedFolders: viewedFolders,
                    symbolWidth: TreeMetrics.symbolWidth(isColumn: isColumn)
                )
            } menu: {
                FileTreeMenu(node: $0, state: state, viewed: viewed, onPick: onPick)
            }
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

    private var font: Font { TreeMetrics.font(isColumn: isColumn) }
}

extension FileTree.Node: TreeNode {
    var subnodes: [Self]? { if case let .folder(folder) = self { folder.children } else { nil } }
    /// It and all that is in it.
    var count: Int { (subnodes ?? []).reduce(1) { $0 + $1.count } }
}

private extension CommitsState {
    /// What the filter found shows wherever it is.
    func isOpen(_ folder: FileTree.Node) -> Bool {
        !foldedFolders.contains(folder.id) || !fileFilter.isEmpty
    }

    /// Not while filtering, when every folder is open: it would show only once the filter is gone.
    func toggle(_ folder: FileTree.Node) {
        guard fileFilter.isEmpty else { return }
        if foldedFolders.remove(folder.id) == nil { foldedFolders.insert(folder.id) }
    }
}

/// A row's menu: a file's as on its header in the diff, a folder's path.
private struct FileTreeMenu: View {
    let node: FileTree.Node
    let state: CommitsState
    let viewed: [String: FileViewedState]?
    /// Called once the diff goes to the file.
    let onPick: () -> Void

    var body: some View {
        switch node {
        case let .folder(folder):
            Button("Copy Path", systemImage: "doc.on.doc") { Platform.copy(folder.path) }
        case let .file(file):
            if let viewed {
                Toggle("Viewed", isOn: Binding(get: { viewed[file.path] == .viewed }, set: { _ in state.toggleViewed(file.path) }))
            }
            // The diff of one added or deleted is all of it already.
            if file.status != "added", file.status != "removed" {
                Button("Show Whole File", systemImage: "arrow.up.and.down.text.horizontal") {
                    state.showWholeFile(file.path)
                    onPick()
                }
            }
            Divider()
            Button("Copy Path", systemImage: "doc.on.doc") { Platform.copy(file.path) }
            if let link = state.loaded.flatMap({ URL(string: FilesDocument.url(of: file.path, in: $0.filesURL)) }) {
                Button("Open on GitHub", systemImage: "arrow.up.right") { Platform.open(link) }
            }
            #if os(macOS)
                if !ReadingWorktree.setting.isEmpty {
                    Button("Open in Zed", systemImage: "chevron.left.forwardslash.chevron.right") { state.page.openInZed?(file.path, nil) }
                }
            #endif
        }
    }
}

/// A row's own content, the same on both platforms.
private struct FileTreeLabel: View {
    let node: FileTree.Node
    let state: CommitsState
    let viewed: [String: FileViewedState]?
    let viewedFolders: [String: FileTree.FolderViewed]?
    let symbolWidth: CGFloat

    var body: some View {
        switch node {
        case let .folder(folder):
            let isOpen = state.isOpen(node)
            let folderViewed = viewedFolders?[folder.path]
            HStack(spacing: 6) {
                Image(systemName: "folder").foregroundStyle(.secondaryText).frame(width: symbolWidth).accessibilityHidden(true)
                Text(folder.name)
                    .truncationMode(.head)
                    .foregroundStyle(folder.isTest ? .tertiaryText : .secondaryText)
                Spacer(minLength: 4)
                // Open, its files say it.
                if !isOpen { size(folder.additions, folder.deletions, isTest: false) }
                if viewedFolders != nil {
                    check(folderViewed != nil, isLight: folderViewed != .all, label: Self.words(folderViewed))
                }
            }
            .lineLimit(1)
            .help([folder.path, Self.words(folderViewed)].filter { !$0.isEmpty }.joined(separator: "\n"))
            #if os(iOS)
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            #endif
        case let .file(file):
            let isViewed = viewed?[file.path] == .viewed
            HStack(spacing: 6) {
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
                if viewed != nil { check(isViewed, label: "Viewed") }
            }
            .lineLimit(1)
            .help(Self.help(file))
        }
    }

    /// Its room is there without it, so the sizes line up. Light, in the tests' gray, where only tests
    /// are left.
    private func check(_ isShown: Bool, isLight: Bool = false, label: String) -> some View {
        Image(systemName: "checkmark")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(isLight ? .tertiaryText : .secondaryText)
            .opacity(isShown ? 1 : 0)
            .accessibilityLabel(label)
            .accessibilityHidden(!isShown)
    }

    private static func words(_ viewed: FileTree.FolderViewed?) -> String {
        switch viewed {
        case nil: ""
        case .all: "Viewed"
        case let .allButTests(count): "Viewed but for \(count) test file\(count == 1 ? "" : "s")"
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
