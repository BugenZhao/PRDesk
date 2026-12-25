import SwiftUI

/// The menu bar on an iPad, and with it the Mac's keys for a keyboard attached to one (SPEC
/// §4.5): the list's single keys act on the selected item, or the chosen ones while the list is
/// choosing. They give way to typing wherever a text field has the keyboard.
///
/// Like the Mac's, the commands read only the model's flags that flip (`hasSelection`,
/// `selectionIsPullRequest`), so moving the selection doesn't rebuild the menus.
struct DeskCommands: Commands {
    let model: AppModel
    /// The window's own doings: its layout is its to know.
    @FocusedValue(\.deskActions) private var desk
    /// The same setting as `DeskView`'s.
    @AppStorage(RowLines.key) private var rowLines = RowLines.two

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Show or Hide the List") { desk?.toggleList() }
                .keyboardShortcut("b")
            Button("Full-Width List") { desk?.toggleTable() }
                .keyboardShortcut("b", modifiers: [.command, .shift])
            Button(rowLines == .two ? "Rows of One Line" : "Rows of Two Lines") {
                rowLines = rowLines == .two ? .one : .two
            }
            Divider()
            Button("Sync Now") { Task { await model.sync() } }
                .keyboardShortcut("r")
            Button("Filter") { if model.takesSingleKeys { model.requestFilterFocus() } }
                .keyboardShortcut("/", modifiers: [])
            Divider()
            Button("Dashboard") { model.mode = .dashboard }
                .keyboardShortcut("1")
            Button("Parity") { model.mode = .parity }
                .keyboardShortcut("2")
            Button("Inbox") { model.mode = .inbox }
                .keyboardShortcut("3")
            Divider()
            Button("Conversation") { model.detailTab = .conversation }
                .keyboardShortcut("1", modifiers: [.command, .option])
                .disabled(!model.selectionIsPullRequest)
            Button("Changes") { model.detailTab = .commits }
                .keyboardShortcut("2", modifiers: [.command, .option])
                .disabled(!model.selectionIsPullRequest)
        }

        CommandMenu("Go") {
            Button("Next Item") { if model.takesSingleKeys { model.moveSelection(by: 1) } }
                .keyboardShortcut("j", modifiers: [])
            Button("Previous Item") { if model.takesSingleKeys { model.moveSelection(by: -1) } }
                .keyboardShortcut("k", modifiers: [])
            // Out of choosing first, the open item staying.
            Button("Deselect") {
                if model.isChoosing { model.stopChoosing() } else { desk?.closeDetail() }
            }
            .keyboardShortcut(.escape, modifiers: [])
            .disabled(!model.hasSelection && !model.isChoosing)
            Divider()
            Button("Back") { model.goBack() }
                .keyboardShortcut("[")
                .disabled(!model.canGoBack)
            Button("Forward") { model.goForward() }
                .keyboardShortcut("]")
                .disabled(!model.canGoForward)
            Divider()
            item("Linked PR", "l", .openLinked)
            item("Agent Session", "t", .openSession)
        }

        CommandMenu("Item") {
            item("Open on GitHub", "o", .openInBrowser)
            item("Open Author's Profile", "u", .openAuthorProfile)
            Button("Copy Link") { perform(.copyLink) }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!hasTargets)
            Button("Comment or Review") { if model.takesSingleKeys { model.requestComposerFocus() } }
                .keyboardShortcut("c", modifiers: [])
                .disabled(!model.hasSelection)
            Divider()
            // Not ⌘A, which is the system's: its menu throws an exception for a key given twice,
            // and the app crashes at the first key pressed.
            Button("Select All Items") {
                model.startChoosing()
                model.chooseAll()
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            Divider()
            item("Mark Read or Unread", "n", .toggleRead)
            item("Pin or Unpin", "p", .togglePin)
            Divider()
            // The same key again clears the Status, as on the Mac.
            item("Desk", "w", .triage(.working))
            item("Tray", "b", .triage(.backlog))
            item("Shelf", "s", .triage(.skipped))
            item("Attic", "m", .triage(.muted))
            Divider()
            item("High Priority", "1", .priority(.high))
            item("Medium Priority", "2", .priority(.medium))
            item("Low Priority", "3", .priority(.low))
            item("No Priority", "0", .priority(nil))
            Divider()
            // 👀 / 🔥 / 🫴 have no key: a message sent can't be taken back, and a stray key
            // shouldn't come near one. 🚀 keeps its own (SPEC §4.5).
            ForEach(BotRequest.allCases, id: \.self) { request in
                item("\(request.emoji) \(request.title)…", request == .merge ? "r" : nil, .sendToBot(request, withNote: true))
            }
        }
    }

    /// Whether there is an item to act on: chosen ones while choosing, the open one otherwise.
    private var hasTargets: Bool { model.isChoosing ? model.hasChosen : model.hasSelection }

    /// What opens something is for one item, the open one; the rest acts on all chosen.
    private static func takesOne(_ action: ItemAction) -> Bool {
        switch action {
        case .openInBrowser, .openAuthorProfile, .openSession, .openLinked: true
        default: false
        }
    }

    /// A command on the open item or the chosen ones, under a single key if it has one.
    private func item(_ title: String, _ key: KeyEquivalent?, _ action: ItemAction) -> some View {
        Button(title) { perform(action) }
            .keyboardShortcut(key.map { KeyboardShortcut($0, modifiers: []) })
            .disabled(Self.takesOne(action) ? !model.hasSelection : !hasTargets)
    }

    private func perform(_ action: ItemAction) {
        guard model.takesSingleKeys else { return }
        if model.isChoosing, !Self.takesOne(action) {
            model.perform(action, on: model.chosenItems.map(\.id))
            return
        }
        guard let id = model.selectedItem?.id else { return }
        // No Priority clears whichever is set: setting the current one again does that.
        if case .priority(nil) = action {
            if let current = model.selectedItem.flatMap(model.board(for:))?.priorityValue {
                model.perform(.priority(current), on: id)
            }
        } else {
            model.perform(action, on: id)
        }
    }
}

extension AppModel {
    /// Selects the item after or before the selected one in the list as shown, which opens it:
    /// the first or the last with nothing selected.
    func moveSelection(by offset: Int) {
        let selections = rows.compactMap(\.selectionID)
        guard !selections.isEmpty else { return }
        guard let current = selection, let index = selections.firstIndex(of: current) else {
            selection = offset > 0 ? selections.first : selections.last
            return
        }
        let next = index + offset
        if selections.indices.contains(next) { selection = selections[next] }
    }
}
