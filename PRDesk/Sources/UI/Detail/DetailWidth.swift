import AppKit
import SwiftUI

/// Widen Detail (⌥⌘B, or a double-click on the pane's divider): the detail pane goes to the widest
/// it may be at the moment (what leaves the list its minimum, up to the pane's own maximum), and
/// the same again puts it back to the width it had. Dragging the divider meanwhile forgets that
/// width, so the next press widens again.
///
/// SwiftUI's inspector has no width to set, only its range: this moves the divider of the
/// `NSSplitView` it is in, as a drag would, a frame at a time.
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
    /// Widen once the pane the press showed is in.
    @ObservationIgnored private var isWideningWhenShown = false
    @ObservationIgnored private var mouseMonitor: Any?
    @ObservationIgnored private weak var observedSplitView: NSSplitView?
    @ObservationIgnored private var resizeObserver: NSObjectProtocol?
    @ObservationIgnored private var animation: DividerAnimation?

    private init() {}

    func toggle() {
        guard UserDefaults.standard.object(forKey: "showsDetail") as? Bool ?? true, let pane = pane() else {
            // Hidden, the press shows the pane and widens it once it is in (one hidden widened
            // comes back so). Shown without its slide, which ends by putting the divider back
            // where it was: moved meanwhile, the pane was left narrow and its content wide.
            if restoreWidth == nil {
                isWideningWhenShown = true
                if let pane = pane() { observe(pane.splitView) }
            }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { UserDefaults.standard.set(true, forKey: "showsDetail") }
            return
        }
        isWideningWhenShown = false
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

    /// Widens the pane the press showed once it is in: without the slide, its first frame at the
    /// window's edge is its last.
    private func settleShowing(_ pane: Pane) {
        guard isWideningWhenShown, !pane.splitView.isSubviewCollapsed(pane.view), pane.view.frame.width > 0,
              abs(pane.view.frame.maxX - pane.splitView.bounds.maxX) < 0.5 else { return }
        isWideningWhenShown = false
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
        animation?.stop()
        let from = pane.view.frame.width
        guard abs(width - from) > 0.5 else { return }
        animation = DividerAnimation(in: pane.splitView) { [weak self] progress in
            guard let self, let pane = self.pane() else { return }
            self.place(from + (width - from) * progress, pane)
            if progress == 1 { self.animation = nil }
        }
    }

    private func place(_ width: CGFloat, _ pane: Pane) {
        // The divider's position is its leading edge; the pane begins past it.
        let position = pane.view.frame.maxX - width - pane.splitView.dividerThickness
        pane.splitView.setPosition(position.rounded(), ofDividerAt: pane.dividerIndex)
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
        guard restoreWidth != nil, animation == nil, !pane.splitView.isSubviewCollapsed(pane.view) else { return }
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

/// Steps a value from 0 to 1 on the display's frames, eased out, over the time the system takes to
/// show or hide a pane.
@MainActor
private final class DividerAnimation: NSObject {
    private let step: (CGFloat) -> Void
    private var link: CADisplayLink?
    private var start: CFTimeInterval?
    private static let duration: CFTimeInterval = 0.25

    init(in view: NSView, step: @escaping (CGFloat) -> Void) {
        self.step = step
        super.init()
        link = view.displayLink(target: self, selector: #selector(frame(_:)))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func frame(_ link: CADisplayLink) {
        let start = start ?? link.timestamp
        self.start = start
        let t = min(1, (link.targetTimestamp - start) / Self.duration)
        // Ease out (cubic): quick to start, as a press should be.
        let progress = t == 1 ? 1 : 1 - pow(1 - t, 3)
        if t == 1 { stop() }
        step(progress)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
