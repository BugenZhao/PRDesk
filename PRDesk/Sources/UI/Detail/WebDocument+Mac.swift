import AppKit
import SwiftUI
import WebKit

/// The Mac's side of `WebDocument`: the find bar, right-click menus, and the view hosting the page.
extension WebDocument {
    /// Runs a Find command (show the bar, next, previous) on the page on screen, if any.
    static func performFind(_ action: NSTextFinder.Action) {
        guard let document = documents.allObjects.first(where: { $0.loadedWebView?.window != nil }) else { return }
        // Diffs are built as they come near the screen; find needs the rest too.
        if action == .showFindInterface, document.kind == .files { document.run("PRDesk.buildExpandedFiles()") }
        document.textFinder.performAction(action)
        // The finder installs its bar but, unlike when closing it, doesn't say it is visible.
        if action == .showFindInterface { document.textFinder.findBarContainer?.isFindBarVisible = true }
    }

    /// Copies the lines selected in the diff on screen as a Markdown code block, wherever the keyboard
    /// is (the comment it is for, say); beeps with none.
    static func copyDiffBlock() {
        guard let page = documents.allObjects.first(where: { $0.kind == .files && $0.loadedWebView?.window != nil }) else { return NSSound.beep() }
        page.webView.evaluateJavaScript("PRDesk.selectedDiffBlock()") { block, _ in
            if let block = block as? String { Platform.copy(block) } else { NSSound.beep() }
        }
    }

    /// Sets up a new web view: no background of its own, and the find bar's client.
    func prepare(_ webView: DocumentWebView) {
        webView.setValue(false, forKey: "drawsBackground")
        textFinder.client = webView
    }

    /// Pops up the menu the page asked for where it was right-clicked.
    func showMenu(_ request: MenuRequest, at point: CGPoint, size _: CGSize = .zero) {
        let menu: NSMenu? = switch request {
        case let .login(login): loginMenu?(login)
        case let .reaction(subject): reactionMenu?(subject)
        case let .file(path, url, viewed, isWhole, foldsTests): fileMenu(path: path, url: url, viewed: viewed, isWhole: isWhole, foldsTests: foldsTests)
        case let .link(url): linkMenu(url)
        }
        guard let menu else { return }
        let location = NSPoint(x: point.x, y: webView.isFlipped ? point.y : webView.bounds.height - point.y)
        menu.popUp(positioning: nil, at: location, in: webView)
    }

    /// The Mac's pages show the link itself (the "More" button is iOS's), but it is answered all
    /// the same.
    private func linkMenu(_ url: String) -> NSMenu? {
        guard let link = URL(string: url) else { return nil }
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("Open on GitHub") { Platform.open(link) })
        menu.addItem(ClosureMenuItem("Copy Link") { Platform.copy(url) })
        return menu
    }

    private func fileMenu(path: String, url: String, viewed: Bool?, isWhole: Bool?, foldsTests: Bool?) -> NSMenu {
        let menu = NSMenu()
        if let viewed, let script = Self.jsonLiteral(path).map({ "PRDesk.toggleViewed(\($0))" }) {
            menu.addItem(ClosureMenuItem("Viewed", state: viewed ? .on : .off) { [weak self] in self?.run(script) })
        }
        if let isWhole, let script = Self.jsonLiteral(path).map({ "PRDesk.toggleWholeFile(\($0))" }) {
            menu.addItem(ClosureMenuItem("Show Whole File", state: isWhole ? .on : .off) { [weak self] in self?.run(script) })
        }
        if let foldsTests, let script = Self.jsonLiteral(path).map({ "PRDesk.toggleTests(\($0))" }) {
            menu.addItem(ClosureMenuItem("Fold Tests", state: foldsTests ? .on : .off) { [weak self] in self?.run(script) })
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        menu.addItem(ClosureMenuItem("Copy Path") { Platform.copy(path) })
        if let link = URL(string: url), !url.isEmpty {
            menu.addItem(ClosureMenuItem("Open on GitHub") { Platform.open(link) })
        }
        if !ReadingWorktree.setting.isEmpty, let openInZed {
            menu.addItem(ClosureMenuItem("Open in Zed") { openInZed(path, nil) })
        }
        return menu
    }
}

/// The page's web view, without the browser-only items of WebKit's context menu.
final class DocumentWebView: WKWebView {
    private static let unwantedMenuItems: Set<String> = [
        "WKMenuItemIdentifierReload", "WKMenuItemIdentifierGoBack", "WKMenuItemIdentifierGoForward",
        "WKMenuItemIdentifierOpenLinkInNewWindow", "WKMenuItemIdentifierOpenImageInNewWindow",
        "WKMenuItemIdentifierOpenMediaInNewWindow", "WKMenuItemIdentifierOpenFrameInNewWindow",
        "WKMenuItemIdentifierDownloadLinkedFile", "WKMenuItemIdentifierDownloadImage",
        "WKMenuItemIdentifierDownloadMedia", "WKMenuItemIdentifierInspectElement",
    ]

    /// The lines of a diff selected as the page was right-clicked, as a Markdown code block.
    var diffBlock: String?
    /// Shows the line of the diff right-clicked in Zed; nil elsewhere.
    var openInZed: (() -> Void)?

    /// Read-only, so the find bar offers no Replace.
    override var isEditable: Bool { false }

    /// The list's single-key shortcuts (j/k, w/b/s/m, 1/2/3, ⌥e, …) keep working while reading the
    /// page; the page has no text fields of its own to type into.
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control]).isEmpty,
           event.charactersIgnoringModifiers != "\u{1b}" || leavesFocusOnEscape,
           let table = ItemNSTableView.list(in: window),
           table.keyHandler?(event) == true
        {
            return
        }
        super.keyDown(with: event)
    }

    /// Esc is the page's own (it doesn't clear the list's selection from here), but leaves the
    /// focus, unless it is for the find bar.
    private var leavesFocusOnEscape: Bool {
        DetailFocus.shared.isOn && (superview as? WebDocumentContainer)?.isFindBarVisible != true
    }

    /// Edit > Paste (⌘V) opens a copied link, as in the list: there is nothing to paste into here.
    /// WebKit's own method isn't in its headers, so this overrides it by its selector.
    @objc(paste:) func paste(_ sender: Any?) {
        ItemNSTableView.list(in: window)?.paste(sender)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        guard item.action == #selector(paste(_:)) else { return super.validateUserInterfaceItem(item) }
        return ItemNSTableView.canPaste(in: window)
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // Said by the page as it is right-clicked, before the menu comes.
        if let diffBlock {
            let item = ClosureMenuItem("Copy as Diff Block") { Platform.copy(diffBlock) }
            item.keyEquivalent = "c"
            item.keyEquivalentModifierMask = [.command, .option]
            let copy = menu.items.firstIndex { $0.identifier?.rawValue == "WKMenuItemIdentifierCopy" }
            menu.insertItem(item, at: copy.map { $0 + 1 } ?? 0)
        }
        if let openInZed, !ReadingWorktree.setting.isEmpty {
            menu.insertItem(ClosureMenuItem("Open in Zed") { openInZed() }, at: 0)
            menu.insertItem(.separator(), at: 1)
        }
        #if DEBUG
            let unwanted = Self.unwantedMenuItems.subtracting(["WKMenuItemIdentifierInspectElement"])
        #else
            let unwanted = Self.unwantedMenuItems
        #endif
        for item in menu.items where unwanted.contains(item.identifier?.rawValue ?? "") {
            menu.removeItem(item)
        }
        // Tidy separators left at the ends or doubled up.
        var previousWasSeparator = true
        for item in menu.items {
            if item.isSeparatorItem, previousWasSeparator { menu.removeItem(item) } else { previousWasSeparator = item.isSeparatorItem }
        }
        if let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
    }
}

/// Hosts a document's web view, which moves into the container that came into the window last: the
/// detail going into the focus has the old one updated once more after that, and it took the web
/// view back with it. An old one takes it again only once it is in no window.
struct WebDocumentView: NSViewRepresentable {
    let document: WebDocument
    let key: String
    let payload: String
    /// How wide the page is read, in the middle of a wider container; nil for all of it.
    var readingWidth: CGFloat?

    func makeNSView(context _: Context) -> WebDocumentContainer {
        let container = WebDocumentContainer(document: document, readingWidth: readingWidth)
        document.render(key: key, payload: payload)
        return container
    }

    func updateNSView(_ container: WebDocumentContainer, context _: Context) {
        container.readingWidth = readingWidth
        if document.webView.window == nil { container.claim() }
        document.render(key: key, payload: payload)
    }

    static func dismantleNSView(_ container: WebDocumentContainer, coordinator _: ()) {
        container.release()
    }

    /// Fill whatever is offered; the page scrolls itself.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView _: WebDocumentContainer, context _: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 300, height: proposal.height ?? 300)
    }
}

/// The web view with the find bar above it when shown.
final class WebDocumentContainer: NSView, @MainActor NSTextFinderBarContainer {
    private let document: WebDocument
    var readingWidth: CGFloat? {
        didSet { if readingWidth != oldValue, webView?.superview === self { sendReadingWidth() } }
    }
    private weak var webView: NSView?

    init(document: WebDocument, readingWidth: CGFloat?) {
        self.document = document
        self.readingWidth = readingWidth
        super.init(frame: .zero)
        Self.all.add(self)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private static let all = NSHashTable<WebDocumentContainer>.weakObjects()

    /// The pages go from the focus to the pane's containers: at once, or its view, made or kept
    /// while the focus slid back, would have them only when something next updates it.
    static func claimAll(leaving stage: NSView?) {
        for container in all.allObjects where stage.map({ !container.isDescendant(of: $0) }) ?? true { container.claim() }
    }

    override var isFlipped: Bool { true }

    /// Takes the web view, once in the window: moved from place to place in one window it keeps
    /// what it has drawn; taken out of it on the way, it came back empty and drew itself again.
    /// Going out of the focus, the pane's is made while the focus still slides, showing the page:
    /// it waits for that (`claimAll`).
    func claim() {
        guard window != nil, !DetailFocus.shared.isLeaving || isInStage else { return }
        let webView = document.webView
        guard webView.superview !== self else { return }
        addSubview(webView)
        self.webView = webView
        sendReadingWidth()
        document.textFinder.findBarContainer = self
        arrange()
        takeKeyboard()
    }

    private var isInStage: Bool { DetailFocus.shared.stage.map(isDescendant(of:)) ?? false }

    private func sendReadingWidth() {
        document.setting("width", "PRDesk.setReadingWidth(\(readingWidth.map { "\(Int($0))" } ?? "null"))")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        claim()
        takeKeyboard()
    }

    /// With the focus on, the page has the keyboard when nothing else on screen does, so space and
    /// the arrows scroll it: as the focus begins (the list, out of sight, had it), and with each
    /// tab and item after. Beside the list it has it from the other tab's page, which leaves it with
    /// nothing: the single keys then did nothing until a click.
    private func takeKeyboard() {
        guard let webView, let window, webView.superview === self else { return }
        let responder = window.firstResponder
        let isFree = responder === window
        if DetailFocus.shared.isOn ? isFree || responder is ItemNSTableView
            : isFree && Self.hasLeftKeyboard || responder !== webView && responder is DocumentWebView
        {
            window.makeFirstResponder(webView)
        }
        Self.hasLeftKeyboard = false
    }

    /// A page went with the keyboard, which the next one takes.
    private static var hasLeftKeyboard = false

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { leaveKeyboard() }
    }

    private func leaveKeyboard() {
        if let webView, webView.superview === self, let window, window.firstResponder === webView { Self.hasLeftKeyboard = true }
    }

    /// Leaves the web view to the next container, unless it has moved on already.
    func release() {
        guard let webView, webView.superview === self else { return }
        leaveKeyboard()
        webView.removeFromSuperview()
    }

    var findBarView: NSView? {
        didSet {
            if let oldValue {
                oldValue.removeFromSuperview()
                NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: oldValue)
            }
            if let findBarView {
                findBarView.isHidden = !findBarShown
                addSubview(findBarView)
                // The bar settles its height after it is shown, without saying so.
                findBarView.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self, selector: #selector(findBarFrameChanged),
                    name: NSView.frameDidChangeNotification, object: findBarView
                )
            }
            arrange()
        }
    }

    @objc private func findBarFrameChanged() {
        arrange()
    }

    private var findBarShown = false

    /// Spelled out for AppKit, which hides the bar through `setFindBarVisible:`, a name Swift
    /// wouldn't give this property on its own.
    var isFindBarVisible: Bool {
        @objc(isFindBarVisible) get { findBarShown }
        @objc(setFindBarVisible:) set {
            findBarShown = newValue
            findBarView?.isHidden = !newValue
            arrange()
        }
    }

    func findBarViewDidChangeHeight() {
        arrange()
    }

    func contentView() -> NSView? {
        webView
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        arrange()
    }

    /// The find bar across the top, the page below it, while it is here: the pane's container is laid
    /// out under the focus too, and gave the page, in the focus's by then, the pane's size.
    private func arrange() {
        var top: CGFloat = 0
        if findBarShown, let findBarView {
            top = findBarView.frame.height
            let frame = NSRect(x: 0, y: 0, width: bounds.width, height: top)
            if findBarView.frame != frame { findBarView.frame = frame }
        }
        guard let webView, webView.superview === self else { return }
        let frame = NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        if webView.frame != frame { webView.frame = frame }
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, systemImage: String? = nil, isEnabled: Bool = true, state: NSControl.StateValue = .off, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        self.isEnabled = isEnabled
        self.state = state
        if let systemImage { image = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil) }
    }

    @available(*, unavailable)
    required init(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func fire() {
        handler()
    }
}
