import AppKit
import SwiftUI

/// The detail pane's width. A double-click on its divider takes the pane to the widest it may be
/// (1000 pt, or what leaves the list its minimum), and another, with the pane at the widest however it got
/// there, puts it back to the width it had before (its usual width when there's none: widened
/// before a relaunch). And the pane comes back from the focus (`DetailFocus`) as wide as it was.
///
/// SwiftUI's inspector has no width to set, only its range, and shown again it is at a width of its
/// own: this moves the divider of the `NSSplitView` it is in, as a drag would, a frame at a time.
@MainActor
final class DetailWidth {
    static let shared = DetailWidth()

    /// The width the pane had before it was widened, to go back to.
    private var restoreWidth: CGFloat?
    /// The width the pane had when the focus took it away, and whether it is to have it as soon
    /// as it is shown.
    private var keptWidth: CGFloat?
    private var isRestoringWhenShown = false
    private var windowHold: NSLayoutConstraint?
    /// A view in the pane, to find the split view from.
    fileprivate weak var anchor: NSView?
    fileprivate var range: ClosedRange<CGFloat> = 0 ... 0
    /// The pane's usual width, to go back to when there's no other.
    fileprivate var idealWidth: CGFloat = 0
    /// What the list keeps beside the pane.
    fileprivate var listMinWidth: CGFloat = 0
    private var mouseMonitor: Any?
    private weak var observedSplitView: NSSplitView?
    private weak var coveredSplitView: NSSplitView?
    private var resizeObserver: NSObjectProtocol?
    private var windowObserver: NSObjectProtocol?
    private var animation: DividerAnimation?

    private init() {}

    private func toggle() {
        guard let pane = pane() else { return }
        if isAtWidest(pane) {
            var width = (restoreWidth ?? idealWidth).clamped(to: range)
            // Gone back to, it would be the widest too (the window got narrower since).
            if width >= range.upperBound - 1 { width = idealWidth.clamped(to: range) }
            setWidth(width, of: pane)
        } else {
            restoreWidth = pane.view.frame.width
            setWidth(range.upperBound, of: pane)
        }
    }

    /// Within a point: the split view puts the divider on the display's pixels.
    private func isAtWidest(_ pane: Pane) -> Bool {
        pane.view.frame.width >= range.upperBound - 1
    }

    /// Remembers the pane's width as the focus takes the pane away.
    func keepWidth() {
        guard let pane = pane(), !pane.splitView.isSubviewCollapsed(pane.view), pane.view.frame.width > 0 else {
            keptWidth = nil
            return
        }
        keptWidth = pane.view.frame.width
    }

    /// Gives the pane that width again once it is back.
    ///
    /// Shown without its slide, the pane would have the window grow by its width, where the screen has
    /// the room, rather than take it from the list: the window's width is held meanwhile.
    func restoreWidthWhenShown() {
        isRestoringWhenShown = keptWidth != nil
        guard isRestoringWhenShown, windowHold == nil, let content = pane()?.splitView.window?.contentView else { return }
        windowHold = content.widthAnchor.constraint(equalToConstant: content.bounds.width)
        windowHold?.isActive = true
    }

    func releaseWindow() {
        windowHold?.isActive = false
        windowHold = nil
    }

    /// Called as the anchor's layout settles.
    fileprivate func paneDidLayOut() {
        guard let pane = pane() else { return }
        observe(pane.splitView)
        settleShowing(pane)
    }

    /// Shown without the slide, the pane's first frame at the window's edge is its last. (Moved
    /// during a slide, which ends by putting the divider back, the pane was left narrow and its
    /// content wide.)
    private func settleShowing(_ pane: Pane) {
        guard isRestoringWhenShown, !pane.splitView.isSubviewCollapsed(pane.view), pane.view.frame.width > 0,
              abs(pane.view.frame.maxX - pane.splitView.bounds.maxX) < 0.5 else { return }
        isRestoringWhenShown = false
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let width = self.keptWidth, let pane = self.pane() { self.place(width.clamped(to: self.range), pane) }
            self.releaseWindow()
        }
    }

    /// How much of the window's width the focus came from, and goes back to; none without a pane.
    var widthUnderFocus: CGFloat {
        guard UserDefaults.standard.object(forKey: "showsDetail") as? Bool ?? true else { return 0 }
        // As it will be given: the window may have got narrower meanwhile.
        return keptWidth?.clamped(to: range) ?? 0
    }

    /// Hides the list and the pane while the focus is all over them, by AppKit: only out of sight,
    /// the list went on following the pointer, and showed its tooltips.
    func setCovered(_ isCovered: Bool) {
        if isCovered { coveredSplitView = observedSplitView }
        coveredSplitView?.isHidden = isCovered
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
        // An inspector's pane begins at the divider's position, its thickness left out (taken off,
        // the pane came back from the focus a point wider each time).
        let position = pane.view.frame.maxX - width
        pane.splitView.setPosition(position, ofDividerAt: pane.dividerIndex)
    }

    /// Watches the pane coming in, and the divider double-clicked.
    private func observe(_ splitView: NSSplitView) {
        guard observedSplitView !== splitView else { return }
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        observedSplitView = splitView
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSSplitView.didResizeSubviewsNotification, object: splitView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.splitViewDidResize() }
        }
        if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
        windowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: splitView.window, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.windowDidResize() }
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

    /// The pane gives way at once in a window made narrower than the list's minimum and the pane (put
    /// on a smaller display, say). SwiftUI takes the pane's width as it is, not the least it may be, for
    /// the window's minimum, and widened the window again. A drag of the window's edge stops there.
    private func windowDidResize() {
        guard let pane = pane(), let window = pane.splitView.window, !window.inLiveResize,
              !pane.splitView.isSubviewCollapsed(pane.view) else { return }
        let room = max(range.lowerBound, window.frame.width - listMinWidth - pane.splitView.dividerThickness)
        if pane.view.frame.width > room { place(room, pane) }
    }

    private func splitViewDidResize() {
        guard let pane = pane() else { return }
        settleShowing(pane)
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
        let idealWidth: CGFloat
        let listMinWidth: CGFloat

        func makeNSView(context _: Context) -> AnchorView { AnchorView() }

        func updateNSView(_ view: AnchorView, context _: Context) {
            DetailWidth.shared.idealWidth = idealWidth
            DetailWidth.shared.listMinWidth = listMinWidth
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
