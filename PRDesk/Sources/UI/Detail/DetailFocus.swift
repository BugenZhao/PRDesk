import AppKit
import SwiftUI

/// Focus (`d`, ⌘D, the ⤢ button): the detail over the whole window, for reviewing, when the list isn't
/// what is being looked at. The list stays as it is underneath, with its selection and place, and
/// its keys go on working (SPEC §6).
///
/// The same press again, or esc, goes back to the list with the pane as wide as it was. Always the
/// viewer's own doing: no tab or item goes into it by itself, and a launch starts without it.
@MainActor @Observable
final class DetailFocus {
    static let shared = DetailFocus()

    /// The detail is over the window: from the press until it has slid back.
    private(set) var isOn = false
    /// The toolbar has the focus's controls, and the pane under it is put away (the toolbar's are
    /// in the middle of the list's part while there is one). It changes a moment after the slide
    /// has begun, either way: it takes as long as all the rest, and would hold up its start.
    private(set) var hasWindow = false
    @ObservationIgnored weak var stage: FocusStageView?
    /// Under the slide's start, what isn't needed to begin it is still to be made.
    var isArriving: Bool { isOn && !hasWindow && !isLeaving }
    /// It is sliding back.
    private(set) var isLeaving = false

    /// The pane's width once it is sliding back to the pane: it is laid out as the pane is from
    /// then on, so that where it ends it covers the pane with the same. (As wide as the window
    /// to the end, it slid away cut off at the window's edge, and the pane's came in only then.)
    private(set) var widthLeaving: CGFloat?

    /// The keys the focus has for itself, tried before the list's; set by the window.
    @ObservationIgnored var keyHandler: ((_ key: String) -> Bool)?
    @ObservationIgnored private var monitor: Any?

    private init() {}

    func toggle() {
        if isOn, !isLeaving { leave() } else { enter() }
    }

    /// Shows or hides the pane beside the list (`i`, ⌘I). From the focus it is hidden: the detail
    /// gives the whole window back to the list.
    func togglePane() {
        let isShown = isOn || UserDefaults.standard.object(forKey: "showsDetail") as? Bool ?? true
        UserDefaults.standard.set(!isShown, forKey: "showsDetail")
        leave()
    }

    func enter() {
        guard !isOn else {
            // Pressed again while it slid back: it turns round where it is.
            guard isLeaving else { return }
            stage?.fadeContent()
            isLeaving = false
            widthLeaving = nil
            DetailWidth.shared.releaseWindow()
            stage?.slideIn()
            changeWindow()
            return
        }
        watchKeys()
        DetailWidth.shared.keepWidth()
        isOn = true
    }

    func leave() {
        guard isOn, !isLeaving else { return }
        isLeaving = true
        DetailWidth.shared.restoreWidthWhenShown()
        guard let stage else {
            hasWindow = false
            return left()
        }
        stage.slideOut { [self] in left() }
        // Its layout first, by itself, and the rest once that is seen: together they were seen
        // only with the slide all but over.
        FrameWait.start(in: stage.window) { [self] in
            takePaneShape()
            changeWindow()
        }
    }

    private func takePaneShape() {
        let width = DetailWidth.shared.widthUnderFocus
        guard isLeaving, width > 0 else { return }
        stage?.fadeContent()
        widthLeaving = width
    }

    /// The focus's layout gives way to the pane's, under it by now, in a fade.
    private func left() {
        stage?.fadeWindow()
        isLeaving = false
        widthLeaving = nil
        isOn = false
        WebDocumentContainer.claimAll(leaving: stage)
        stage = nil
    }

    /// Once the slide's first frame is on its way. At once, not with the inspector's own slide:
    /// that would end by putting the divider elsewhere (`DetailWidth`).
    func changeWindow() {
        FrameWait.start(in: stage?.window) { [self] in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            stage?.fadeToolbar()
            withTransaction(transaction) { hasWindow = isOn && !isLeaving }
        }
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

/// Runs something once what was changed before it is on screen: on the second frame from now, as
/// the first is what shows it. By the display, not a time: a layout that took longer than the time
/// was shown together with what was to come after it.
@MainActor
private final class FrameWait: NSObject {
    private let action: () -> Void
    private var frames = 0

    private init(_ action: @escaping () -> Void) { self.action = action }

    /// On the display a window is on, or at once without one.
    static func start(in window: NSWindow?, then action: @escaping () -> Void) {
        guard let view = window?.contentView else { return action() }
        // The link keeps its target.
        view.displayLink(target: FrameWait(action), selector: #selector(frame(_:))).add(to: .main, forMode: .common)
    }

    @objc private func frame(_ link: CADisplayLink) {
        frames += 1
        guard frames == 2 else { return }
        link.invalidate()
        action()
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
            .help(isOn ? "Back to the list (D, ⌘D or esc)" : "Give the detail the whole window (D or ⌘D)")
            .disabled(!isOn && !model.hasSelection)
    }
}
