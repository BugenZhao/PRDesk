import SwiftUI
import UIKit

/// The list going between the detail's sidebar and the whole window's width, animated: its edge
/// moves and what is in its rows with it (`ListWidth`), the detail pushed out or in beside it (or
/// covered, where the list floats over it).
///
/// The split view itself goes from two columns to one at once, whatever animation the change is
/// made with. But the list's views live through it (the same hosting controller, collection view
/// and cells, put into another navigation controller), so once the change is made, and before it
/// is seen, the list's column is put back to where it was and moved from there a frame at a time.
/// - The column's view is moved, not the navigation controller's in it, which the column puts
///   back to its own bounds before every commit.
/// - A frame at a time, not by a `UIView` animation: the rows' own content doesn't follow one.
@MainActor
final class ListTransition: NSObject {
    private static var current: ListTransition?

    /// Makes `change`, which puts the split view into one column or back into two, and moves the
    /// list from where it was. Where there is no list on screen to move, the window dissolves.
    ///
    /// `listWidth` is the rows' part in it, on its way to `step` meanwhile.
    static func run(_ listWidth: ListWidth, to step: CGFloat, change: () -> Void) {
        current?.finish()
        guard !UIAccessibility.isReduceMotionEnabled, let split = UISplitViewController.desk, let window = split.view.window
        else { return change() }
        guard let column = split.listColumn, column.convert(column.bounds, to: window).maxX > 0 else {
            dissolve(window)
            return change()
        }
        let transition = ListTransition(window: window, split: split, column: column, listWidth: listWidth)
        current = transition
        listWidth.begin(to: step)
        change()
        transition.waitForChange()
    }

    private let window: UIWindow
    private let split: UISplitViewController
    private let listWidth: ListWidth
    private let wasCollapsed: Bool
    /// Where the list was, in the window, and how large the window was.
    private let from: CGRect
    private let windowSize: CGSize
    private let spring = Spring(duration: 0.38, bounce: 0)

    /// The bar over the list as it was, which fades over the bar as it is (another one), and the
    /// detail as it was, which is gone from a split view of one column. The rows need no such
    /// fade: they begin as they were.
    private let oldBar: UIView?
    private let oldDetail: UIView?
    private let barClip = UIView()
    private let detailClip = UIView()

    private var link: UIUpdateLink?
    private var frames: CADisplayLink?
    private var start: CFTimeInterval?
    private weak var column: UIView?
    private weak var detail: UIView?
    private var to = CGRect.zero
    private var displayMode = UISplitViewController.DisplayMode.automatic
    /// The list floats over the detail, which stays where it is.
    private var floats: Bool

    private init(window: UIWindow, split: UISplitViewController, column: UIView, listWidth: ListWidth) {
        self.window = window
        self.listWidth = listWidth
        self.split = split
        wasCollapsed = split.isCollapsed
        from = column.convert(column.bounds, to: window)
        windowSize = window.bounds.size
        floats = !split.isCollapsed && split.displayMode == .oneOverSecondary
        let rest = CGRect(x: from.maxX, y: 0, width: windowSize.width - from.maxX, height: windowSize.height)
        func snapshot(_ rect: CGRect) -> UIView? {
            window.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero)
        }
        // Not of a floating list: a snapshot leaves out the blur of its glass, and the detail would
        // be sharp under it.
        let bar = split.listNavigation?.navigationBar
        let barBottom = bar.map { $0.convert($0.bounds, to: window).maxY } ?? 0
        oldBar = floats || barBottom <= 0 ? nil : snapshot(CGRect(x: from.minX, y: 0, width: from.width, height: barBottom))
        oldDetail = wasCollapsed || rest.width <= 0 ? nil : snapshot(rest)
        super.init()
        // But the detail's takes touches: one beside a floating list would put it away from under this.
        barClip.isUserInteractionEnabled = false
        if let oldBar { barClip.addSubview(oldBar) }
        if let oldDetail { detailClip.addSubview(oldDetail) }
        barClip.clipsToBounds = true
        detailClip.clipsToBounds = true
    }

    /// The change comes with one of the next updates: looked for at the end of each, just before
    /// Core Animation commits it. (An observer of the run loop is too late: SwiftUI's updates are
    /// committed without the run loop coming to wait.)
    private func waitForChange() {
        let deadline = CACurrentMediaTime() + 0.5
        guard let scene = window.windowScene else { return finish() }
        let link = UIUpdateLink(windowScene: scene)
        link.addAction(to: .beforeCATransactionCommit) { [weak self] _, info in
            guard let self else { return }
            if self.column != nil {
                self.tick(at: info.estimatedPresentationTime)
                return
            }
            self.window.layoutIfNeeded()
            if self.split.isCollapsed != self.wasCollapsed, let column = self.split.listColumn {
                self.begin(column)
            } else if CACurrentMediaTime() > deadline {
                self.finish()
            }
        }
        link.isEnabled = true
        self.link = link
        // It only watches updates: having it ask for them (`requiresContinuousUpdates`) traps in
        // UIKit (iOS 27.2). A display link asks for them.
        let frames = CADisplayLink(target: self, selector: #selector(frame))
        frames.add(to: .main, forMode: .common)
        self.frames = frames
    }

    @objc private func frame() {}

    private func begin(_ column: UIView) {
        self.column = column
        to = column.frame
        displayMode = split.displayMode
        if !split.isCollapsed {
            floats = split.displayMode == .oneOverSecondary
            detail = split.detailNavigation?.viewIfLoaded?.superview
        }
        window.addSubview(detailClip)
        window.addSubview(barClip)
        listWidth.hold(max(from.width, to.width))
        place(0)
        UIView.animate(withDuration: 0.15) { self.barClip.alpha = 0 }
    }

    private func tick(at time: TimeInterval) {
        guard let start else {
            // Making the change takes a while: the time counts from the first frame after it.
            start = time
            place(0)
            return
        }
        let progress = spring.value(target: 1.0, time: time - start)
        if progress > 0.999 { finish() } else { place(progress) }
    }

    private func place(_ progress: CGFloat) {
        guard let column, let container = column.superview, isUndisturbed else { return finish() }
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        let from = container.convert(from, from: window)
        let frame = CGRect(
            x: mix(from.minX, to.minX), y: mix(from.minY, to.minY),
            width: mix(from.width, to.width), height: mix(from.height, to.height)
        )
        UIView.performWithoutAnimation {
            listWidth.place(progress, width: frame.width)
            column.frame = frame
            column.layoutIfNeeded()
            let shown = container.convert(frame, to: window)
            barClip.frame = CGRect(x: shown.minX, y: 0, width: shown.width, height: oldBar?.bounds.height ?? 0)
            detailClip.frame = CGRect(x: shown.maxX, y: 0, width: max(0, windowSize.width - shown.maxX), height: windowSize.height)
            oldDetail?.frame.origin.x = floats ? self.from.maxX - shown.maxX : 0
            if !floats { detail?.transform = CGAffineTransform(translationX: frame.maxX - to.maxX, y: 0) }
        }
    }

    /// Neither the window nor the split view's columns changed meanwhile: otherwise where the list
    /// ends is the split view's to say.
    private var isUndisturbed: Bool {
        window.bounds.size == windowSize && split.isCollapsed != wasCollapsed && split.displayMode == displayMode
    }

    private func finish() {
        link?.isEnabled = false
        frames?.invalidate()
        link = nil
        detail?.transform = .identity
        listWidth.end()
        if let column {
            if isUndisturbed { column.frame = to }
            column.superview?.setNeedsLayout()
        }
        for view in [barClip, detailClip] { view.removeFromSuperview() }
        if Self.current === self { Self.current = nil }
    }

    /// The window goes from how it looked to how it looks: a transition on its layer, which takes
    /// in whatever this turn of the run loop changes.
    private static func dissolve(_ window: UIWindow) {
        let transition = CATransition()
        transition.type = .fade
        transition.duration = 0.28
        transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        window.layer.add(transition, forKey: "deskLayout")
    }
}
