import SwiftUI
import UIKit

/// What can be done with the chosen items, at the foot of the list while it is choosing: the
/// same actions as the Mac's on several selected rows, through `AppModel.perform`, which takes
/// them as a group (a toggle clears what all of them have, and sets it on all otherwise).
///
/// The list goes on choosing after an action, so another can follow; its rows stay where they
/// are meanwhile (`AppModel.selectRows`). Each button is a view of its own, so a row chosen
/// redraws these and not the desk.
struct ChosenReadButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.chosenItems
        // Nothing chosen, or anything unread among it: reading is what it would do.
        let reads = items.isEmpty || items.contains(where: model.isUnread)
        Button(reads ? "Mark as Read" : "Mark as Unread", systemImage: reads ? "envelope.open" : "envelope.badge") {
            model.perform(.toggleRead, on: items.map(\.id))
        }
        .disabled(items.isEmpty)
    }
}

struct ChosenPinButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Pins are for what the dashboard can show (`AppModel.perform`).
        let items = model.chosenItems.filter { model.isOnBoard($0) && !$0.isParity }
        let unpins = !items.isEmpty && items.allSatisfy { model.board(for: $0)?.isPinned == true }
        Button(unpins ? "Unpin" : "Pin", systemImage: unpins ? "pin.slash" : "pin") {
            model.perform(.togglePin, on: items.map(\.id))
        }
        .disabled(items.isEmpty)
    }
}

struct ChosenStatusMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.chosenItems.filter { model.isOnBoard($0) }
        Menu("Status", systemImage: "square.stack") {
            GroupToggle(of: items, has: { model.listedTriage(for: $0) == nil }) { clear(items) } label: {
                Text("Triage")
            }
            ForEach(TriageStatus.settable, id: \.self) { status in
                GroupToggle(of: items, has: { model.listedTriage(for: $0) == status }) {
                    // Not where all have it on the board already, which would clear it.
                    if !items.allSatisfy({ model.triage(for: $0) == status }) {
                        model.perform(.triage(status), on: items.map(\.id))
                    }
                } label: {
                    Label(status.rawValue, systemImage: status.symbol)
                }
            }
        }
        .menuOrder(.fixed)
        .disabled(items.isEmpty)
    }

    /// Back to Triage: setting what an item has again clears it, so each Status's items together.
    private func clear(_ items: [Item]) {
        for (status, items) in Dictionary(grouping: items, by: { model.triage(for: $0) }) {
            if let status { model.perform(.triage(status), on: items.map(\.id)) }
        }
    }
}

struct ChosenPriorityMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.chosenItems.filter { model.isOnBoard($0) }
        Menu("Priority", systemImage: "exclamationmark") {
            ForEach(Priority.allCases, id: \.self) { priority in
                toggle(priority, of: items) { Label(priority.optionName, systemImage: priority.symbol) }
            }
            toggle(nil, of: items) { Text("No Priority") }
        }
        .menuOrder(.fixed)
        .disabled(items.isEmpty)
    }

    private func toggle(_ priority: Priority?, of items: [Item], @ViewBuilder label: () -> some View) -> some View {
        GroupToggle(of: items, has: { model.board(for: $0)?.priorityValue == priority }) {
            if !items.allSatisfy({ model.board(for: $0)?.priorityValue == priority }) {
                model.perform(.priority(priority), on: items.map(\.id))
            }
        } label: {
            label()
        }
    }
}

struct ChosenAreaMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.chosenItems.filter { model.isOnBoard($0) }
        Menu("Area", systemImage: "square.grid.2x2") {
            ForEach(Area.allCases, id: \.self) { area in
                toggle(area, of: items) { Text(area.name) }
            }
            toggle(nil, of: items) { Text("No Area") }
        }
        .menuOrder(.fixed)
        .disabled(items.isEmpty)
    }

    private func toggle(_ area: Area?, of items: [Item], @ViewBuilder label: () -> some View) -> some View {
        GroupToggle(of: items, has: { model.board(for: $0)?.areaValue == area }) {
            if !items.allSatisfy({ model.board(for: $0)?.areaValue == area }) {
                model.perform(.area(area), on: items.map(\.id))
            }
        } label: {
            label()
        }
    }
}

/// The rest: the links, the bots, and taking the last change back. What opens an item elsewhere
/// (GitHub, its session, its author) is for one at a time, and isn't here.
struct ChosenMoreMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.chosenItems
        let ids = items.map(\.id)
        let requests = BotRequest.allCases.filter { request in items.contains { model.canSend(request, for: $0) } }
        Menu("More", systemImage: "ellipsis") {
            if !items.isEmpty {
                Section {
                    Button(items.count == 1 ? "Copy Link" : "Copy Links", systemImage: "link") {
                        model.perform(.copyLink, on: ids)
                    }
                    if items.contains(where: model.canAddToDesk) {
                        Button("Add to Desk", systemImage: "plus") { model.perform(.addToDesk, on: ids) }
                    }
                }
                Section("Grok Bot") {
                    ControlGroup {
                        ForEach(requests, id: \.self) { request in
                            Button {
                                model.perform(.sendToBot(request, withNote: true), on: ids)
                            } label: {
                                Label { Text(request.title) } icon: { Image(uiImage: ItemMenu.picture(of: request.emoji)) }
                            }
                        }
                    }
                }
            }
            if let name = model.undoName {
                Button("Undo \(name)", systemImage: "arrow.uturn.backward") { model.undoManager.undo() }
            }
        }
        .menuOrder(.fixed)
        .disabled(items.isEmpty && model.undoName == nil)
    }
}

/// How many are chosen, in the bar's title place.
struct ChosenCount: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let count = model.chosenIDs.count
        Text(count == 0 ? "Select Items" : "\(count) Selected")
            .font(.headline)
            .monospacedDigit()
            .lineLimit(1)
            .contentTransition(.numericText(value: Double(count)))
            .animation(.snappy(duration: 0.2), value: count)
    }
}

struct ChooseAllButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.hasChosenAll {
            Button("Deselect All") { model.chooseNone() }
        } else {
            Button("Select All") { model.chooseAll() }
        }
    }
}

struct ChoosingDoneButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Done", systemImage: "checkmark", role: .confirm) {
            withAnimation { model.stopChoosing() }
        }
    }
}

/// What the bar over the list has while choosing, over the list's foot while a search has the bar.
/// Over it, not at its head: that moved the rows from under the fingers choosing them.
struct ChoosingStrip: View {
    var body: some View {
        ZStack {
            HStack {
                ChooseAllButton()
                    .tint(.primary)
                    .padding(.leading, 12)
                Spacer()
                ChoosingDoneButton()
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
            }
            ChosenCount()
        }
        .padding(6)
        .frame(maxWidth: 420)
        .glassEffect(.regular.tint(Color(uiColor: .tertiarySystemBackground).opacity(0.8)), in: .capsule)
    }
}

/// A menu's item for what several items may have: checked where all do, a dash where only some.
private struct GroupToggle<Label: View>: View {
    private struct Source {
        let isOn: Binding<Bool>
    }

    private let sources: [Source]
    private let label: Label

    /// `action` is done once for them all, whichever way the menu's toggle goes.
    init(of items: [Item], has: (Item) -> Bool, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        let states = items.map(has)
        // The toggle sets each of its sources: the first stands for them all. Two are enough to
        // say all, some or none.
        let shown = states.isEmpty ? [false] : [states.allSatisfy(\.self), states.contains(true)]
        sources = shown.enumerated().map { index, isOn in
            Source(isOn: Binding(get: { isOn }, set: { _ in if index == 0 { action() } }))
        }
        self.label = label()
    }

    var body: some View {
        Toggle(sources: sources, isOn: \.isOn) { label }
    }
}

/// The touches and clicks on the list: whether one is under way, and the ⌘ or ⇧ it came with,
/// which SwiftUI's buttons don't say on iOS. A recognizer that never recognizes, so it takes
/// nothing from the list's own.
struct ListTouches: UIGestureRecognizerRepresentable {
    /// Not observed: read by a row's action and the list's selection, right after the event.
    @MainActor
    final class Record {
        var modifiers: UIKeyModifierFlags = []
        fileprivate var isDown = false
        fileprivate var ended = ContinuousClock.now - .seconds(1)

        /// A touch is under way, or just was: the list may say what it chose a little after.
        var isRecent: Bool { isDown || ContinuousClock.now - ended < .milliseconds(500) }
    }

    let record: Record

    final class Recognizer: UIGestureRecognizer {
        var record: Record?

        override func touchesBegan(_: Set<UITouch>, with event: UIEvent) {
            record?.modifiers = event.modifierFlags
            record?.isDown = true
        }

        override func touchesEnded(_: Set<UITouch>, with event: UIEvent) { lift(event) }
        override func touchesCancelled(_: Set<UITouch>, with event: UIEvent) { lift(event) }

        private func lift(_ event: UIEvent) {
            let left = event.touches(for: self)?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
            guard !left else { return }
            record?.ended = .now
            state = .failed
        }

        override func reset() {
            super.reset()
            guard record?.isDown == true else { return }
            record?.isDown = false
            record?.ended = .now
        }

        override func canPrevent(_: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by _: UIGestureRecognizer) -> Bool { false }
    }

    func makeUIGestureRecognizer(context _: Context) -> Recognizer {
        let recognizer = Recognizer()
        recognizer.record = record
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        return recognizer
    }
}
