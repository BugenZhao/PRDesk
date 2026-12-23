import AppKit
import SwiftUI

/// Focus (⌥⌘B, the ⤢ button): the detail over the whole window, for reviewing, when the list isn't
/// what is being looked at. The list stays as it is underneath, with its selection and place, and
/// its keys go on working (SPEC §6).
///
/// The same press again, or esc, goes back to the list with the pane as wide as it was. Always the
/// viewer's own doing: no tab or item goes into it by itself, and a launch starts without it.
@MainActor @Observable
final class DetailFocus {
    static let shared = DetailFocus()

    private(set) var isOn = false

    /// The keys the focus has for itself, tried before the list's; set by the window.
    @ObservationIgnored var keyHandler: ((_ key: String) -> Bool)?
    @ObservationIgnored private var monitor: Any?

    private init() {}

    func toggle() {
        if isOn { leave() } else { enter() }
    }

    func enter() {
        guard !isOn else { return }
        DetailWidth.shared.keepWidth()
        watchKeys()
        set(true)
    }

    func leave() {
        guard isOn else { return }
        DetailWidth.shared.restoreWidthWhenShown()
        set(false)
    }

    /// At once: the inspector's slide would show the list growing under the detail, or end by
    /// putting the divider elsewhere (`DetailWidth`).
    private func set(_ isOn: Bool) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { self.isOn = isOn }
    }

    /// The list and the pages take the single keys themselves. With the focus on, the keyboard may
    /// also be with the file tree, or with nothing: its keys then come from here. Never while text
    /// is typed.
    private func watchKeys() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // The event isn't sendable; it is only read, on the main thread it came on.
            nonisolated(unsafe) let event = event
            return MainActor.assumeIsolated { DetailFocus.shared.takes(event) } ? nil : event
        }
    }

    private func takes(_ event: NSEvent) -> Bool {
        guard isOn, let window = event.window, window.attachedSheet == nil,
              let list = ItemNSTableView.list(in: window) else { return false }
        switch window.firstResponder {
        case is NSText, is DocumentWebView, is ItemNSTableView: return false
        default: return list.keyHandler?(event) == true
        }
    }
}

/// Goes into the focus, and back out of it.
struct FocusButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let isOn = DetailFocus.shared.isOn
        Button(
            isOn ? "Back to List" : "Focus on Detail",
            systemImage: isOn ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        ) { DetailFocus.shared.toggle() }
            .help(isOn ? "Back to the list (⌥⌘B or esc)" : "Give the detail the whole window (⌥⌘B)")
            .disabled(!isOn && !model.hasSelection)
    }
}
