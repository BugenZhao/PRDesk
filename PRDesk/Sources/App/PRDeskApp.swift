import SwiftUI

@main
struct PRDeskApp: App {
    @State private var model: AppModel
    @NSApplicationDelegateAdaptor(PushDelegate.self) private var delegate
    /// Set in General settings; ⌘-dragging the icon out of the menu bar clears it too.
    @AppStorage("showsMenuBarExtra") private var showsMenuBarExtra = true

    init() {
        // Tooltips carry details the dense list leaves out, so show them almost at once (AppKit's
        // default waits about a second). A registered default, so `defaults write` still wins.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 300])
        do {
            _model = State(initialValue: try AppModel(db: .openDefault()))
        } catch {
            fatalError("Failed to open the database: \(error)")
        }
    }

    var body: some Scene {
        Window("PR Desk", id: "main") {
            MainView()
                .environment(model)
        }
        .defaultSize(width: 1360, height: 860)
        .commands { AppCommands(model: model) }

        Settings {
            SettingsView()
                .environment(model)
        }

        MenuBarExtra(isInserted: $showsMenuBarExtra) {
            MenuBarContent()
                .environment(model)
        } label: {
            MenuBarLabel(model: model)
        }
    }
}

extension PushDelegate {
    /// The desk keeps syncing with its window closed, as a mail app does. Left to SwiftUI, an app
    /// whose one main scene is a `Window` quits with it unless the menu bar extra is shown, so
    /// closing the window with the extra turned off quit the app. The Dock icon or the extra
    /// brings the window back.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
}

/// The menu bar extra's icon and unread count. A view of its own, so a new count redraws just
/// the label rather than re-evaluating every scene.
private struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        if TestCopy.isOne {
            Text("TEST")
        } else if model.unreadInboxCount == 0 {
            Image(systemName: "tray")
        } else {
            Image(systemName: "tray.full")
            Text(String(model.unreadInboxCount))
        }
    }
}

/// The app's menu commands. Kept apart from the scenes and reading only what their enabled states
/// need, so moving the selection doesn't rebuild the menus.
private struct AppCommands: Commands {
    let model: AppModel
    /// The same setting as `MainView`'s, which shows the pane.
    @AppStorage("showsDetail") private var showsDetail = true

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            let isFocused = DetailFocus.shared.isOn
            // Hidden from the focus, the detail gives the window back to the list.
            Button(showsDetail || isFocused ? "Hide Detail" : "Show Detail") {
                showsDetail = !(showsDetail || isFocused)
                DetailFocus.shared.leave()
            }
            .keyboardShortcut("b")
            Button(isFocused ? "Back to List" : "Focus on Detail") { DetailFocus.shared.toggle() }
                .keyboardShortcut("d")
                .disabled(!isFocused && !model.hasSelection)
            Divider()
            Button("Sync Now") {
                Task { await model.sync() }
            }
            .keyboardShortcut("r")
            Divider()
            Button("Dashboard") { model.mode = .dashboard }
                .keyboardShortcut("1")
            Button("Parity") { model.mode = .parity }
                .keyboardShortcut("2")
            Button("Inbox") { model.mode = .inbox }
                .keyboardShortcut("3")
            Divider()
            // The detail pane's tabs, as Xcode numbers its inspectors.
            Button("Conversation") { model.detailTab = .conversation }
                .keyboardShortcut("1", modifiers: [.command, .option])
                .disabled(!model.selectionIsPullRequest)
            Button("Commits") { model.detailTab = .commits }
                .keyboardShortcut("2", modifiers: [.command, .option])
                .disabled(!model.selectionIsPullRequest)
        }
        CommandMenu("Go") {
            Button("Back") { model.goBack() }
                .keyboardShortcut("[")
                .disabled(!model.canGoBack)
            Button("Forward") { model.goForward() }
                .keyboardShortcut("]")
                .disabled(!model.canGoForward)
            Divider()
            // Also system-wide (`GlobalHotKey`), so it works from Yab.
            Button("Show Browser Tab") { model.showBrowserTab() }
                .keyboardShortcut("d", modifiers: [.command, .option, .control])
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            // The list answers with all its selected rows; elsewhere (e.g. reading the
            // conversation) it is the item in the detail pane.
            Button("Copy Link") {
                if !NSApp.sendAction(#selector(ItemNSTableView.copyItemLinks(_:)), to: nil, from: nil),
                   let id = model.selectedItem?.id {
                    model.perform(.copyLink, on: id)
                }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(!model.hasSelection)
            // The lines selected in the diff, for a comment.
            Button("Copy as Diff Block") { WebDocument.copyDiffBlock() }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(!model.selectionIsPullRequest || model.detailTab != .commits)
        }
        // In the conversation or files of the detail pane, wherever focus is.
        CommandGroup(after: .textEditing) {
            Button("Find…") { WebDocument.performFind(.showFindInterface) }
                .keyboardShortcut("f")
            Button("Find Next") { WebDocument.performFind(.nextMatch) }
                .keyboardShortcut("g")
            Button("Find Previous") { WebDocument.performFind(.previousMatch) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }
        // Works wherever focus is; `o` in the list does the same for the selected rows.
        CommandGroup(after: .newItem) {
            Button("Open on GitHub") {
                if let id = model.selectedItem?.id { model.perform(.openInBrowser, on: id) }
            }
            .keyboardShortcut("o")
            .disabled(!model.hasSelection)
            Button("Open Author's Profile") {
                if let id = model.selectedItem?.id { model.perform(.openAuthorProfile, on: id) }
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(!model.hasSelection)
        }
    }
}
