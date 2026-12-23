import AppKit
import SwiftUI

/// What the focus shows (`DetailFocus`), over the list and the pane, which stay as they are under
/// it: nothing of theirs is laid out again. It slides out from where the pane is to the window's
/// leading edge, and back.
///
/// In a hosting view of its own, for one layer to slide: Core Animation does that by itself,
/// smoothly while the main thread is busy with the views and the toolbar.
struct FocusStage<Content: View>: NSViewRepresentable {
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> FocusStageView {
        let view = FocusStageView(rootView: rootView(context))
        DetailFocus.shared.stage = view
        return view
    }

    func updateNSView(_ view: FocusStageView, context: Context) {
        view.hosting.rootView = rootView(context)
    }

    /// Fill whatever is offered.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: FocusStageView, context _: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    private func rootView(_ context: Context) -> AnyView {
        AnyView(content().environment(\.self, context.environment))
    }
}

/// The detail over the window; on its way back, as wide as the pane it goes to, at its leading end.
struct FocusedDetail: View {
    let pages: DetailPages

    var body: some View {
        let width = DetailFocus.shared.widthLeaving
        // Updated once more as it goes away, with no width to leave at any longer: taken for the
        // focus then, it told the pages, by now the pane's, that they were in it.
        DetailView(pages: pages, isFocused: width == nil && DetailFocus.shared.isOn)
            .frame(width: width)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The ground the inspector gives it beside the list, for the header, the toolbar, the
            // file tree and the composer. The pages have an opaque one over it (`pageGround`).
            .background { InspectorGround().ignoresSafeArea() }
    }
}

@MainActor
final class FocusStageView: NSView {
    let hosting: NSHostingView<AnyView>
    /// In, and back out: the way back ends in a fade more.
    private static let (durationIn, durationOut): (CFTimeInterval, CFTimeInterval) = (0.32, 0.24)

    init(rootView: AnyView) {
        hosting = NSHostingView(rootView: rootView)
        // The window's sizes are not up to it, nor worked out again for it.
        hosting.sizingOptions = []
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    /// The title bar is clear here for the header's ground to show, and lets clicks through where
    /// it has no control. A double-click is taken here for it. (Handed back to the title bar, clicks
    /// came here again, for good.)
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return isTitleBar(superview?.convert(point, to: nil) ?? point) ? self : hit
    }

    private func isTitleBar(_ point: NSPoint) -> Bool {
        window.map { point.y > $0.contentLayoutRect.maxY } ?? false
    }

    /// What keeps the title bar in the region the window server moves the window by, as it does by
    /// any title bar, without the app.
    override var mouseDownCanMoveWindow: Bool { true }

    /// So a press goes no further: passed on, it reached the window, which began a move of its own on
    /// top of the server's.
    override func mouseDown(with event: NSEvent) {
        if !isTitleBar(event.locationInWindow) { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 2, isTitleBar(event.locationInWindow) else { return super.mouseUp(with: event) }
        // What System Settings has a title bar's double-click do; unset, or to fill, it zooms.
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "None": break
        case "Minimize": window?.performMiniaturize(nil)
        default: window?.performZoom(nil)
        }
    }

    private var isIn = false
    /// Counts the slides: one that another took over from doesn't get to say it is done.
    private var slides = 0

    /// The first time SwiftUI lays this out in the window, later ones before it is in it: with
    /// nothing laid out again there, it never slid in, and the list was never put out of sight.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard !isIn, window != nil, bounds.width > 0 else { return }
        isIn = true
        fadeWindow()
        slideIn()
        DetailFocus.shared.changeWindow()
    }

    func slideIn() {
        slide(from: paneEdge, to: 0) { DetailWidth.shared.setCovered(true) }
    }

    /// Slides back to where the pane is, or out of the window where there is none.
    func slideOut(then done: @escaping @MainActor () -> Void) {
        DetailWidth.shared.setCovered(false)
        // Pressed again before it had come in.
        guard isIn else {
            isIn = true
            return done()
        }
        slide(from: 0, to: paneEdge, then: done)
    }

    /// What the window shows now fades into what it shows next, the pages too: the window server
    /// has the picture, so nothing is drawn for it.
    func fadeWindow() {
        window?.contentView?.layer?.add(Self.fade(), forKey: kCATransition)
    }

    /// The toolbar's items change all at once, and the file tree comes with them.
    func fadeToolbar() {
        window?.standardWindowButton(.closeButton)?.superview?.layer?.add(Self.fade(), forKey: kCATransition)
        if DetailFocus.shared.isArriving { fadeContent() }
    }

    /// Its layout changes on the way back, and again if it turns round.
    func fadeContent() {
        hosting.layer?.add(Self.fade(), forKey: kCATransition)
    }

    private static func fade() -> CATransition {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.12
        // Until it begins, what was there: the new layout flashed for a frame before the fade.
        fade.fillMode = .both
        return fade
    }

    private var paneEdge: CGFloat {
        max(0, bounds.width - DetailWidth.shared.widthUnderFocus)
    }

    /// From where it is, if it is still on its way the other way.
    private func slide(from start: CGFloat, to end: CGFloat, then done: @escaping @MainActor () -> Void) {
        slides += 1
        let slide = slides
        guard let layer = hosting.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return done() }
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        let isTurning = layer.animation(forKey: "slide") != nil
        animation.fromValue = isTurning ? layer.presentation()?.value(forKeyPath: "transform.translation.x") ?? start : start
        animation.toValue = end
        animation.duration = end == 0 ? Self.durationIn : Self.durationOut
        // Quick to start, as a press should be, and a long way to settle.
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
        // Stays where it ends until the view is gone, or the pane would flash under it.
        animation.fillMode = .both
        animation.isRemovedOnCompletion = end == 0
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { if self?.slides == slide { done() } }
        }
        layer.add(animation, forKey: "slide")
        CATransaction.commit()
    }
}
