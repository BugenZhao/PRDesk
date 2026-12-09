import AppKit
import SwiftUI

/// Widen Detail (⌥⌘B, or a double-click on the pane's divider): the detail pane goes to the widest
/// it may be at the moment (what leaves the list its minimum, up to the pane's own maximum), and
/// the same again puts it back to the width it had. Dragging the divider meanwhile forgets that
/// width, so the next press widens again.
///
/// SwiftUI's inspector has no width to set, only its range: this moves the divider of the
/// `NSSplitView` it is in, as a drag would.
@MainActor @Observable
final class DetailWidth {
    static let shared = DetailWidth()

    /// The width to go back to while the pane is widened; the menu's title follows it.
    private(set) var restoreWidth: CGFloat?
    var isWidened: Bool { restoreWidth != nil }

    /// What the pane was widened to, to tell a drag of the divider from the window's own changes.
    @ObservationIgnored private var widenedTo: CGFloat = 0
    /// A view in the pane, to find the split view from.
    @ObservationIgnored fileprivate weak var anchor: NSView?
    @ObservationIgnored fileprivate var range: ClosedRange<CGFloat> = 0 ... 0
    /// Widen once the pane the press showed is in, at the width it had hidden.
    @ObservationIgnored private var widensWhenShownAt: CGFloat?
    @ObservationIgnored private var mouseMonitor: Any?
    @ObservationIgnored private weak var observedSplitView: NSSplitView?
    @ObservationIgnored private var resizeObserver: NSObjectProtocol?

    private init() {}

    func toggle() {
        guard UserDefaults.standard.object(forKey: "showsDetail") as? Bool ?? true, let pane = pane() else {
            // Hidden, the press shows the pane and widens it, once it is in at the width it kept
            // (one hidden widened comes back so; one not shown since the app started has none,
            // and is only shown). Shown without its slide, which ends by putting the divider
            // back where it was: moved meanwhile, the pane was left narrow and its content wide.
            if restoreWidth == nil, let pane = pane(), pane.view.frame.width > 0 {
                observe(pane.splitView)
                widensWhenShownAt = pane.view.frame.width
            }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { UserDefaults.standard.set(true, forKey: "showsDetail") }
            return
        }
        widensWhenShownAt = nil
        if let restoreWidth {
            setWidth(restoreWidth.clamped(to: range), of: pane)
            self.restoreWidth = nil
        } else {
            widen(pane)
        }
    }

    private func widen(_ pane: Pane) {
        let current = pane.view.frame.width
        guard current < range.upperBound - 0.5 else { return }
        restoreWidth = current
        widenedTo = range.upperBound
        setWidth(range.upperBound, of: pane)
    }

    /// Called as the anchor's layout settles.
    fileprivate func paneDidLayOut() {
        guard let pane = pane() else { return }
        observe(pane.splitView)
        settleShowing(pane)
    }

    /// Widens the pane the press showed once it is all in at its width.
    private func settleShowing(_ pane: Pane) {
        guard let width = widensWhenShownAt, !pane.splitView.isSubviewCollapsed(pane.view),
              abs(pane.view.frame.maxX - pane.splitView.bounds.maxX) < 0.5,
              abs(pane.view.frame.width - width) < 0.5 else { return }
        widensWhenShownAt = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, let pane = self.pane() else { return }
            self.widen(pane)
        }
    }

    // MARK: The split view

    private struct Pane {
        let splitView: NSSplitView
        /// The split view's arranged subview the pane is in.
        let view: NSView
        let dividerIndex: Int
    }

    private func pane() -> Pane? {
        var view = anchor
        while let child = view, let parent = child.superview {
            if let splitView = parent as? NSSplitView, splitView.isVertical,
               let index = splitView.arrangedSubviews.firstIndex(of: child), index > 0
            {
                return Pane(splitView: splitView, view: child, dividerIndex: index - 1)
            }
            view = parent
        }
        return nil
    }

    private func setWidth(_ width: CGFloat, of pane: Pane) {
        let splitView = pane.splitView
        // The divider's position is its leading edge; the pane begins past it.
        let position = pane.view.frame.maxX - width - splitView.dividerThickness
        splitView.setPosition(position, ofDividerAt: pane.dividerIndex)
    }

    /// Watches the divider being dragged (to forget the width to go back to) and double-clicked.
    private func observe(_ splitView: NSSplitView) {
        guard observedSplitView !== splitView else { return }
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        observedSplitView = splitView
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSSplitView.didResizeSubviewsNotification, object: splitView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.splitViewDidResize() }
        }
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard event.clickCount == 2 else { return event }
            let (point, windowNumber) = (event.locationInWindow, event.windowNumber)
            let handled = MainActor.assumeIsolated {
                guard let self, self.isOnDivider(point, inWindow: windowNumber) else { return false }
                self.toggle()
                return true
            }
            return handled ? nil : event
        }
    }

    private func splitViewDidResize() {
        guard let pane = pane() else { return }
        settleShowing(pane)
        guard restoreWidth != nil, !pane.splitView.isSubviewCollapsed(pane.view) else { return }
        // Moved by a drag (the window resizing moves the list, not the pane) or squeezed by the
        // window getting narrower: either way it is no longer as widened.
        if abs(pane.view.frame.width - widenedTo) > 0.5 { restoreWidth = nil }
    }

    private func isOnDivider(_ location: NSPoint, inWindow windowNumber: Int) -> Bool {
        guard let pane = pane(), pane.splitView.window?.windowNumber == windowNumber,
              !pane.splitView.isSubviewCollapsed(pane.view) else { return false }
        let point = pane.splitView.convert(location, from: nil)
        guard pane.splitView.bounds.contains(point) else { return false }
        // The divider is thin; the split view takes drags a few points either side of it.
        let leading = pane.view.frame.minX - pane.splitView.dividerThickness
        return point.x >= leading - 4 && point.x <= pane.view.frame.minX + 4
    }
}

extension DetailWidth {
    /// Put in the detail pane: tells `DetailWidth` where the pane is and how wide it may get.
    struct Anchor: NSViewRepresentable {
        let range: ClosedRange<CGFloat>

        func makeNSView(context _: Context) -> AnchorView { AnchorView() }

        func updateNSView(_ view: AnchorView, context _: Context) {
            DetailWidth.shared.range = range
        }
    }

    /// Behind the pane at its size, so its layout comes with the pane's.
    final class AnchorView: NSView {
        override func hitTest(_: NSPoint) -> NSView? { nil }

        // SwiftUI may make more than one, only one of them shown.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { DetailWidth.shared.anchor = self }
        }

        override func layout() {
            super.layout()
            DetailWidth.shared.paneDidLayOut()
        }
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
