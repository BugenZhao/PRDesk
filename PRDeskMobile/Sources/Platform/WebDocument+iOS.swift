import SwiftUI
import UIKit
import WebKit

/// The page's web view on iOS: WebKit's own, with a clear background.
typealias DocumentWebView = WKWebView

/// The iOS side of `WebDocument`: the view hosting the page, and its menus (people, reactions,
/// files), which the desk shows as popovers (`PageMenu`).
extension WebDocument {
    func prepare(_ webView: DocumentWebView) {
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        // Reading on puts the keyboard away: a phone's has no key for that.
        webView.scrollView.keyboardDismissMode = .onDrag
    }

    /// The page gives the point in its own coordinates, which are the web view's.
    /// A button's menu comes out of the button (`size`), a held point's out of the point.
    func showMenu(_ request: MenuRequest, at point: CGPoint, size: CGSize = .zero) {
        switch request {
        case let .link(url):
            guard let link = URL(string: url) else { return }
            showSystemMenu(UIMenu(children: [
                UIAction(title: "Open on GitHub", image: UIImage(systemName: "arrow.up.right")) { _ in Platform.open(link) },
                UIAction(title: "Copy Link", image: UIImage(systemName: "link")) { _ in Platform.copy(url) },
            ]), from: CGRect(origin: point, size: size))
        case let .file(path, url, viewed, isWhole, foldsTests):
            let menu = fileMenu(path: path, url: url, viewed: viewed, isWhole: isWhole, foldsTests: foldsTests)
            showSystemMenu(menu, from: CGRect(origin: point, size: size))
        case .login, .reaction:
            menuHandler?(request, webView.convert(point, to: nil))
        }
    }

    /// A file's: from its ⋯ (where the Mac has ↗) or held header. Its path is the menu's title.
    private func fileMenu(path: String, url: String, viewed: Bool?, isWhole: Bool?, foldsTests: Bool?) -> UIMenu {
        var actions: [UIMenuElement] = []
        if let viewed, let literal = Self.jsonLiteral(path) {
            // Its checkmark is the mark; a picture of a box beside it read as ticked either way.
            actions.append(UIAction(title: "Viewed", state: viewed ? .on : .off) { [weak self] _ in
                self?.run("PRDesk.toggleViewed(\(literal))")
            })
        }
        if let isWhole, let literal = Self.jsonLiteral(path) {
            actions.append(UIAction(title: "Show Whole File", state: isWhole ? .on : .off) { [weak self] _ in
                self?.run("PRDesk.toggleWholeFile(\(literal))")
            })
        }
        if let foldsTests, let literal = Self.jsonLiteral(path) {
            actions.append(UIAction(title: "Fold Tests", state: foldsTests ? .on : .off) { [weak self] _ in
                self?.run("PRDesk.toggleTests(\(literal))")
            })
        }
        actions.append(UIAction(title: "Copy Path", image: UIImage(systemName: "doc.on.doc")) { _ in Platform.copy(path) })
        if let link = URL(string: url), !url.isEmpty {
            actions.append(UIAction(title: "Open on GitHub", image: UIImage(systemName: "arrow.up.right")) { _ in Platform.open(link) })
        }
        return UIMenu(title: path, children: actions)
    }

    /// The system's menu, out of a button of the page's as out of a bar's ⋯ (or out of a point
    /// held). Only a control presents one, so a button of no look is laid over the page's for as
    /// long as the menu is up.
    private func showSystemMenu(_ menu: UIMenu, from rect: CGRect) {
        let scrollView = webView.scrollView
        for stale in scrollView.subviews where stale is PageMenuButton {
            stale.removeFromSuperview()
        }
        let frame = webView.convert(rect, to: scrollView)
        let button = PageMenuButton(frame: frame.insetBy(dx: min(0, frame.width / 2 - 1), dy: min(0, frame.height / 2 - 1)))
        button.showsMenuAsPrimaryAction = true
        button.menu = menu
        scrollView.addSubview(button)
        button.performPrimaryAction()
    }
}

/// Stands in for a button of the page while its menu is up (`showCommentMenu`), in the scroll
/// view so it moves with the page, and gone with the menu.
private final class PageMenuButton: UIButton {
    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        if let animator {
            animator.addCompletion { [weak self] in self?.removeFromSuperview() }
        } else {
            removeFromSuperview()
        }
    }
}

/// Holding a link to another item (or a right click on it): its card as the preview, which opens
/// the item when tapped, and what can be done with the link. As on holding a row of the list; a
/// tap still opens the item at once.
extension WebDocument {
    @objc(webView:contextMenuConfigurationForElement:completionHandler:)
    func webView(
        _ webView: WKWebView, contextMenuConfigurationForElement element: WKContextMenuElementInfo,
        completionHandler: @escaping @MainActor (UIContextMenuConfiguration?) -> Void
    ) {
        previewedLink = element.linkURL.flatMap { linkPreview?($0) }
        // Any other link is left to the system, which previews its page.
        guard let url = element.linkURL, let preview = previewedLink else { return completionHandler(nil) }
        let configuration = UIContextMenuConfiguration {
            LinkPreviewController(preview: preview, window: webView.window)
        } actionProvider: { [weak self] _ in
            self?.linkMenu(preview, url: url)
        }
        Task {
            // What the app has is read first, so that the card comes whole.
            if !preview.needsFetch { await preview.load() }
            completionHandler(configuration)
            if preview.needsFetch { await preview.load() }
        }
    }

    @objc(webView:contextMenuForElement:willCommitWithAnimator:)
    func webView(
        _: WKWebView, contextMenuForElement element: WKContextMenuElementInfo,
        willCommitWithAnimator animator: any UIContextMenuInteractionCommitAnimating
    ) {
        animator.addCompletion { [weak self, previewedLink] in
            guard let url = element.linkURL else { return }
            if previewedLink != nil { self?.openLink?(url.absoluteString) } else { Platform.open(url) }
        }
    }

    private func linkMenu(_ preview: LinkPreview, url: URL) -> UIMenu {
        let open = UIAction(title: "Open", image: UIImage(systemName: "arrow.right.circle")) { [weak self] _ in
            self?.openLink?(url.absoluteString)
        }
        let links = UIMenu(options: .displayInline, preferredElementSize: .medium, children: [
            UIAction(title: "GitHub", image: UIImage(systemName: "arrow.up.right")) { _ in Platform.open(url) },
            UIAction(title: "Copy Link", image: UIImage(systemName: "link")) { _ in Platform.copy(url.absoluteString) },
        ])
        // Known only once the item is.
        let add = UIDeferredMenuElement.uncached { completion in
            Task {
                await preview.load()
                guard preview.canAddToDesk else { return completion([]) }
                completion([UIAction(title: "Add to Desk", image: UIImage(systemName: "plus")) { _ in preview.addToDesk() }])
            }
        }
        // An item the app has is known at once, without a line that says it is loading.
        let isSettled = !preview.needsFetch && !preview.canAddToDesk
        return UIMenu(children: [links, open] + (isSettled ? [] : [add]))
    }
}

/// A link's card as a context menu's preview, which grows as the item is fetched.
private final class LinkPreviewController: UIHostingController<AnyView> {
    init(preview: LinkPreview, window: UIWindow?) {
        let width = window?.bounds.width ?? 375
        let maxWidth = DeskLayout.previewMaxWidth(isCompact: window?.traitCollection.horizontalSizeClass != .regular, width: width)
        super.init(rootView: AnyView(
            PreviewFrame(maxWidth: maxWidth) { LinkPreviewCard(preview: preview) }.environment(preview.model)
        ))
        sizingOptions = .preferredContentSize
        preferredContentSize = sizeThatFits(in: UIView.layoutFittingExpandedSize)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// A document's page. It reaches up under whatever is laid over its top (the navigation bar, a
/// pane's header, a `pageBar`): the web view starts its content below all of that and scrolls it
/// underneath, and reports how far to the pane's `PageScroll`.
struct WebDocumentView: View {
    let document: WebDocument
    let key: String
    let payload: String
    @Environment(PageScroll.self) private var scroll: PageScroll?
    @Environment(AppModel.self) private var model
    /// A hundred points as the viewer's text size scales body text: how much larger than the
    /// default it is, in hundredths (a metric of 1 comes back rounded to 1 at every size).
    @ScaledMetric(relativeTo: .body) private var scaledHundred: CGFloat = 100

    /// The page's zoom over its 13 px base: a size up, as the stylesheet has it, times the
    /// viewer's text size, which scales the pages as it does the rest of the app, within what
    /// their layout can take.
    private var zoom: CGFloat {
        min(1.2 * scaledHundred / 100, 2.2)
    }

    var body: some View {
        WebDocumentHost(
            document: document, key: key, payload: payload, scroll: scroll,
            chromeHeight: scroll?.chromeHeight ?? 0, bottomRoom: scroll?.bottomRoom ?? 0, zoom: zoom,
            refresh: { [model] in await model.refreshDetail() }
        )
        // To the window's foot too, under the home indicator.
        .ignoresSafeArea(.container, edges: [.top, .bottom])
    }
}

/// Hosts a document's web view, which moves into whichever container is showing.
private struct WebDocumentHost: UIViewRepresentable {
    let document: WebDocument
    let key: String
    let payload: String
    let scroll: PageScroll?
    /// The chrome SwiftUI lays over the page's top, which UIKit's safe area doesn't know of.
    let chromeHeight: CGFloat
    /// Room to leave under the page's end beyond the system's own.
    let bottomRoom: CGFloat
    /// The page's zoom (`WebDocumentView.zoom`).
    let zoom: CGFloat
    /// Fetches the item again, for the page pulled down.
    let refresh: () async -> Void

    @MainActor
    final class Coordinator {
        var scroll: PageScroll?
        weak var observed: UIScrollView?
        var observation: NSKeyValueObservation?

        func observe(_ scrollView: UIScrollView) {
            guard observed !== scrollView else { return report(scrollView) }
            observed = scrollView
            observation = scrollView.observe(\.contentOffset, options: [.initial, .new]) { [weak self] scrollView, _ in
                MainActor.assumeIsolated { self?.report(scrollView) }
            }
        }

        /// From the top of the page as laid out, below everything over it. This runs inside the
        /// web view's layout at times, so it reads nothing observed (see `PageScroll`).
        func report(_ scrollView: UIScrollView) {
            guard let scroll else { return }
            scroll.source = ObjectIdentifier(self)
            scroll.report(offset: scrollView.contentOffset.y)
        }

        func stop() {
            observation = nil
            if let scroll, scroll.source == ObjectIdentifier(self) { scroll.report(offset: 0) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PageContainer {
        let container = PageContainer()
        update(container, context: context)
        return container
    }

    func updateUIView(_ container: PageContainer, context: Context) {
        update(container, context: context)
    }

    static func dismantleUIView(_: PageContainer, coordinator: Coordinator) {
        coordinator.stop()
    }

    private func update(_ container: PageContainer, context: Context) {
        let webView = document.webView
        if webView.superview !== container {
            webView.removeFromSuperview()
            webView.frame = container.bounds
            webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(webView)
        }
        // The page leaves room at its top for the bars and the chrome (WebKit's own scrolling
        // takes no notice of a scroll view inset), and aims what it scrolls to below the bars,
        // which stay once the chrome has scrolled away.
        container.onBarsChange = { [document, chromeHeight, bottomRoom] top, bottom in
            let insets = [top, top + chromeHeight, bottom + bottomRoom + 8].map { String(Int($0.rounded())) }
            document.setting("insets", "PRDesk.setInsets(\(insets.joined(separator: ", ")))")
        }
        container.applyInsets(force: true)
        container.refresh = refresh
        document.setting("textScale", "PRDesk.setTextScale(\(String(format: "%.3f", zoom)))")
        document.render(key: key, payload: payload)
        context.coordinator.scroll = scroll
        context.coordinator.observe(webView.scrollView)
    }
}

/// The view a page's web view sits in, under the system's bars: it tells how much of it they
/// cover, which UIKit's safe area knows (what SwiftUI lays over the page it doesn't).
final class PageContainer: UIView {
    /// Told how much of the view the system's bars cover at its top and its foot.
    var onBarsChange: ((CGFloat, CGFloat) -> Void)?
    var refresh: (() async -> Void)?
    /// For the page pulled down. The container's own, though the web view moves between containers:
    /// taking another's targets off (`removeTarget(nil, …)`) takes off those it works by itself, and
    /// it neither shows nor fires again.
    private lazy var refreshControl: UIRefreshControl = {
        let control = UIRefreshControl()
        control.addTarget(self, action: #selector(pulledDown), for: .valueChanged)
        return control
    }()
    private var reported: UIEdgeInsets?

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        applyInsets()
    }

    func applyInsets(force: Bool = false) {
        guard let scrollView = subviews.lazy.compactMap({ ($0 as? DocumentWebView)?.scrollView }).first else { return }
        // Set only when they change: this runs at every update of the view.
        if scrollView.contentInsetAdjustmentBehavior != .never { scrollView.contentInsetAdjustmentBehavior = .never }
        let bars = safeAreaInsets
        let indicators = UIEdgeInsets(top: bars.top, left: 0, bottom: bars.bottom, right: 0)
        if scrollView.verticalScrollIndicatorInsets != indicators { scrollView.verticalScrollIndicatorInsets = indicators }
        guard force || bars != reported else { return }
        reported = bars
        // The page starts at the view's top, its room for the bars its own: left where the system
        // puts it, the control would be under them.
        refreshControl.bounds.origin.y = -bars.top
        if scrollView.refreshControl !== refreshControl { scrollView.refreshControl = refreshControl }
        onBarsChange?(bars.top, bars.bottom)
    }

    @objc private func pulledDown(_ control: UIRefreshControl) {
        Task {
            await refresh?()
            control.endRefreshing()
        }
    }
}
