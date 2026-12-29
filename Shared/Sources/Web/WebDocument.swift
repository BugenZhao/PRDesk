#if os(macOS)
    import AppKit
#else
    import UIKit
#endif
import WebKit

/// One page of the detail pane (the conversation or the files diff) in a single web view.
///
/// The page loads once and lives as long as the detail pane: showing another item sends it new
/// JSON, which it patches in by block id. Scrolling, text selection and find are the browser's, so
/// long timelines and diffs scroll at full speed, and nothing has to measure web content heights.
/// What differs by platform (the view hosting it, menus, find) is in each app's `WebDocument+…`.
@MainActor
final class WebDocument: NSObject {
    enum Kind: String {
        case timeline, files
    }

    /// A menu the page asks for: right-clicking (or long-pressing) a person, a reaction button or
    /// a file's header.
    enum MenuRequest {
        case login(String)
        case reaction(subject: String)
        /// `viewed` is the file's "Viewed" mark, nil when the page offers none; `isWhole` whether
        /// all of the file is shown, nil when the diff leaves nothing of it out; `foldsTests` whether
        /// the tests inside it are folded, nil when it has none that would be.
        case file(path: String, url: String, viewed: Bool?, isWhole: Bool?, foldsTests: Bool?)
        /// A comment's own link, from the "More" button under it (iOS).
        case link(String)
    }

    let kind: Kind
    /// Opens issue or PR `number` of a repository (`owner/name`) in the app, for a link to it.
    var openLink: ((String) -> Void)?
    /// Adds or takes back the viewer's reaction on a node, for clicking a reaction under it.
    var toggleReaction: ((Reaction.Content, String) -> Void)?
    /// Ticks or clears a file's "Viewed" mark, by path.
    var setFileViewed: ((String, Bool) -> Void)?

    /// The file at the top of the page, by the document's key and path, as it changes.
    var fileReached: ((String, String?) -> Void)?
    /// The conversation's entry being read, by the outline's id, with the key of the document.
    var entryReached: ((String, String?) -> Void)?
    /// New entries of the conversation have been on screen for a moment: the document's key, and
    /// how new each was (`ConversationOutline.Anchor.newAt`) by the outline's id.
    var entriesSeen: ((String, [String: Date]) -> Void)?

    /// Fetches a changed file's text as the document of that key leaves it, by path, for its colors and
    /// the lines between the changes; nil when it can't.
    var loadFileText: ((String) async -> String?)?

    #if os(macOS)
        /// Shows a file of the diff in Zed, by path, at a line of it as the change leaves it.
        var openInZed: ((String, Int?) -> Void)?
    #endif

    #if os(iOS)
        /// Shows a menu the page asks for at a point of the window, set by the view showing the page.
        var menuHandler: ((MenuRequest, CGPoint) -> Void)?
        /// The preview for a link being held, and what opens it; nil for a link with none (to the
        /// item the page is of, or to no item).
        var linkPreview: ((URL) -> LinkPreview?)?
        /// The link whose preview is shown.
        var previewedLink: LinkPreview?
    #endif

    #if os(macOS)
        /// The pointer is on a link to another item (`repo`, number, the link's place in the web
        /// view), or no longer on one.
        var hoverLink: ((LinkHover?) -> Void)?
        /// The menu for right-clicking a person, set by the view showing the page.
        var loginMenu: ((String) -> NSMenu)?
        /// The menu of reactions to add on a comment, review or description, by node id.
        var reactionMenu: ((String) -> NSMenu?)?

        /// The find bar over the page (⌘F), WebKit being the text finder's client.
        let textFinder: NSTextFinder = {
            let finder = NSTextFinder()
            finder.isIncrementalSearchingEnabled = true
            finder.incrementalSearchingShouldDimContentView = false
            return finder
        }()
    #endif

    /// Every page's base URL, so relative links in GitHub's HTML resolve.
    static let baseURL = URL(string: "https://github.com/")!

    init(kind: Kind) {
        self.kind = kind
        super.init()
        Self.documents.add(self)
    }

    /// Every document, to find the one on screen.
    static let documents = NSHashTable<WebDocument>.weakObjects()

    /// Created on first use: views holding a document are initialized far more often than shown.
    private(set) var loadedWebView: DocumentWebView?
    var webView: DocumentWebView {
        if let loadedWebView { return loadedWebView }
        let webView = makeWebView()
        loadedWebView = webView
        return webView
    }

    private var isReady = false
    private var shownKey: String?
    private var sentPayload: String?
    /// The latest render, waiting for the page to be ready.
    private var pendingRender: String?
    /// Settings scripts by name, run again whenever the page (re)loads.
    private var settings: [String: String] = [:]
    /// One-off scripts waiting for the page, in order.
    private var pendingScripts: [String] = []
    /// A place to go to (`PRDesk.reveal`) once the document for `key` shows it; given up after a
    /// few renders.
    private var pendingPlace: (id: UUID, key: String, place: [String: Any], tries: Int)?

    /// Shows `payload`, a JSON document for the page; a new `key` starts the page over.
    func render(key: String, payload: String) {
        guard payload != sentPayload else { return }
        sentPayload = payload
        if key != shownKey {
            shownKey = key
            if pendingPlace?.key != key { pendingPlace = nil }
            #if os(macOS)
                hoverLink?(nil)
            #endif
            // Hidden until the new document is in, rather than showing the previous item's.
            setPageShown(false)
        }
        guard isReady else {
            pendingRender = payload
            return
        }
        send(payload)
    }

    private func send(_ payload: String) {
        let function = kind == .timeline ? "renderTimeline" : "renderFiles"
        webView.callAsyncJavaScript(
            "PRDesk.\(function)(JSON.parse(payload))",
            arguments: ["payload": payload], in: nil, in: .page
        ) { [weak self] result in
            if case let .failure(error) = result {
                NSLog("PR Desk: rendering the \(self?.kind.rawValue ?? "") page failed: \(error)")
            }
            self?.setPageShown(true)
            #if os(macOS)
                self?.textFinder.noteClientStringWillChange()
            #endif
            self?.revealPendingPlace()
        }
    }

    private func setPageShown(_ shown: Bool) {
        #if os(macOS)
            webView.alphaValue = shown ? 1 : 0
        #else
            webView.alpha = shown ? 1 : 0
        #endif
    }

    /// Goes to a place in the document for `key`, now if it shows it, or after a later render.
    func reveal(_ place: [String: Any], key: String) {
        pendingPlace = (UUID(), key, place, 0)
        if isReady, shownKey == key, pendingRender == nil, sentPayload != nil { revealPendingPlace() }
    }

    private func revealPendingPlace() {
        guard let pending = pendingPlace, pending.key == shownKey else { return }
        webView.callAsyncJavaScript(
            "return PRDesk.reveal(place)", arguments: ["place": pending.place], in: nil, in: .page
        ) { [weak self] result in
            guard let self, pendingPlace?.id == pending.id else { return }
            let found = (try? result.get()) as? Bool == true
            if found || pending.tries >= 2 { pendingPlace = nil } else { pendingPlace?.tries += 1 }
        }
    }

    /// Runs a script now, or once the page is ready.
    func run(_ script: String) {
        if isReady {
            webView.evaluateJavaScript(script)
        } else {
            pendingScripts.append(script)
        }
    }

    /// The views that have the page in front of the viewer. More than one for a moment, as the detail
    /// moves: the one going away says so after the new one has come.
    private var viewers: Set<UUID> = []

    /// Tells the page whether a view has it in front of the viewer, not a tab beside it or behind
    /// another app: what is new on it is only read then.
    func setInSight(_ isInSight: Bool, by viewer: UUID) {
        if isInSight { viewers.insert(viewer) } else { viewers.remove(viewer) }
        setting("inSight", "PRDesk.setInSight(\(!viewers.isEmpty))")
    }

    /// Runs a script that sets up the page, now and after any reload.
    func setting(_ name: String, _ script: String) {
        guard settings[name] != script else { return }
        settings[name] = script
        run(script)
    }

    private func pageReady() {
        isReady = true
        for script in settings.values { webView.evaluateJavaScript(script) }
        if let pendingRender {
            self.pendingRender = nil
            send(pendingRender)
        }
        for script in pendingScripts { webView.evaluateJavaScript(script) }
        pendingScripts = []
    }

    private func makeWebView() -> DocumentWebView {
        let controller = WKUserContentController()
        controller.add(WeakMessageHandler(self), name: "prdesk")
        for script in WebResources.scripts(for: kind) {
            controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.setURLSchemeHandler(AvatarSchemeHandler.shared, forURLScheme: AvatarSchemeHandler.scheme)
        #if os(iOS)
            // An iPad takes pages as a desktop would by default, and then sizes their text by
            // rules of its own: the page's zoom moved its boxes and left the text as small as
            // it was. As a phone's, the text follows the zoom.
            configuration.defaultWebpagePreferences.preferredContentMode = .mobile
        #endif
        let webView = DocumentWebView(frame: .zero, configuration: configuration)
        webView.underPageBackgroundColor = .clear
        webView.allowsBackForwardNavigationGestures = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        #if DEBUG
            webView.isInspectable = true
        #endif
        prepare(webView)
        load(webView)
        return webView
    }

    private func load(_ webView: WKWebView) {
        isReady = false
        webView.loadHTMLString(WebResources.page(kind), baseURL: Self.baseURL)
    }

    private func sendFileText(key: String, path: String) {
        let load = loadFileText
        Task {
            let text = await load?(path)
            // An argument, not a literal: these run to hundreds of kilobytes.
            _ = try? await webView.callAsyncJavaScript(
                "PRDesk.setFileText(key, path, text)",
                arguments: ["key": key, "path": path, "text": text ?? NSNull()], in: nil, contentWorld: .page
            )
        }
    }

    /// `value` as a JavaScript literal.
    static func jsonLiteral(_ value: some Encodable) -> String? {
        (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }
}

extension WebDocument: WKScriptMessageHandler {
    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        let point = CGPoint(x: body["x"] as? Double ?? 0, y: body["y"] as? Double ?? 0)
        // A button's, from the point (its top leading corner); none for a point held.
        let size = CGSize(width: body["width"] as? Double ?? 0, height: body["height"] as? Double ?? 0)
        switch type {
        case "ready":
            pageReady()
        case "loadMermaid":
            webView.evaluateJavaScript(WebResources.mermaidJS)
        case "loadHighlighter":
            webView.callAsyncJavaScript(
                "PRDesk.startHighlighter(source, modules)", arguments: WebResources.highlighter, in: nil, in: .page
            )
        case "loginMenu":
            if let login = body["login"] as? String { showMenu(.login(login), at: point) }
        case "reactionMenu":
            if let subject = body["subject"] as? String { showMenu(.reaction(subject: subject), at: point) }
        case "linkMenu":
            if let url = body["url"] as? String { showMenu(.link(url), at: point, size: size) }
        case "react":
            if let subject = body["subject"] as? String, let content = (body["content"] as? String).flatMap(Reaction.Content.init) {
                toggleReaction?(content, subject)
            }
        case "openProfile":
            if let login = body["login"] as? String { AppModel.openProfile(login) }
        case "openItem":
            if let url = body["url"] as? String { openLink?(url) }
        #if os(macOS)
            case "linkHover":
                if let repo = body["repo"] as? String, let number = body["number"] as? Int,
                   let width = body["width"] as? Double, let height = body["height"] as? Double
                {
                    hoverLink?(LinkHover(repo: repo, number: number, rect: CGRect(origin: point, size: CGSize(width: width, height: height)), webView: webView))
                }
            case "diffSelection":
                webView.diffBlock = body["block"] as? String
                webView.openInZed = (body["path"] as? String).flatMap { path in
                    let line = body["line"] as? Int
                    return openInZed.map { open in { open(path, line) } }
                }
            case "linkLeave":
                hoverLink?(nil)
        #endif
        case "fileMenu":
            if let path = body["path"] as? String {
                let menu = MenuRequest.file(
                    path: path, url: body["url"] as? String ?? "", viewed: body["viewed"] as? Bool,
                    isWhole: body["whole"] as? Bool, foldsTests: body["testsFolded"] as? Bool
                )
                showMenu(menu, at: point, size: size)
            }
        case "fileText":
            if let key = body["key"] as? String, let path = body["path"] as? String { sendFileText(key: key, path: path) }
        case "currentFile":
            if let key = body["key"] as? String { fileReached?(key, body["path"] as? String) }
        case "currentEntry":
            if let key = body["key"] as? String { entryReached?(key, body["id"] as? String) }
        case "entriesSeen":
            if let key = body["key"] as? String, let seen = body["seen"] as? [String: Double] {
                entriesSeen?(key, seen.mapValues(Date.init(timeIntervalSinceReferenceDate:)))
            }
        case "fileViewed":
            if let path = body["path"] as? String, let viewed = body["viewed"] as? Bool { setFileViewed?(path, viewed) }
        default:
            break
        }
    }
}

extension WebDocument: WKNavigationDelegate, WKUIDelegate {
    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.navigationType == .linkActivated {
            // In-page anchors (footnotes) scroll; every other link opens in the browser.
            if url.fragment != nil, url.absoluteString.hasPrefix(Self.baseURL.absoluteString + "#") { return .allow }
            Platform.open(url)
            return .cancel
        }
        // Only the page itself loads here: a dropped file or a frame in a body never replaces it.
        return url == Self.baseURL || url.scheme == "about" ? .allow : .cancel
    }

    func webView(_: WKWebView, createWebViewWith _: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures _: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { Platform.open(url) }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Start over with the last document; the page's own state (scroll, expansion) is gone.
        pendingRender = sentPayload
        shownKey = nil
        load(webView)
    }
}

/// Breaks the retain cycle between a content controller and its handler.
final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?

    init(_ target: any WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
