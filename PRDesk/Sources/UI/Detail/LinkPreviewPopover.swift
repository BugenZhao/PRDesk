import AppKit
import SwiftUI

/// A link to another item under the pointer, in a detail page.
struct LinkHover {
    let repo: String
    let number: Int
    /// The link's place in the web view.
    let rect: CGRect
    let webView: NSView
}

/// The card shown for a link to another item while the pointer rests on it (SPEC §6).
///
/// It is only to look at: the pointer goes through it to the page (a card may lie over the next
/// link), it takes no keys, and a key, a click or a scroll puts it away.
@MainActor
final class LinkPreviewPopover {
    /// How long the pointer rests on a link before its card shows; with a card showing, the next
    /// link's takes its place sooner, though not for each of the links passed on the way.
    private static let delay = Duration.milliseconds(400)
    private static let nextDelay = Duration.milliseconds(120)
    /// How long a card stays once the pointer is off its link, for a link nearby to take over.
    private static let grace = Duration.milliseconds(150)
    private static let widths: ClosedRange<CGFloat> = 320...440

    private var popover: NSPopover?
    private var pending: Task<Void, Never>?
    private var monitor: Any?
    private var resignObserver: (any NSObjectProtocol)?

    /// The pointer is on a link, or (nil) off the one it was on.
    func hover(_ hover: LinkHover?, model: AppModel) {
        pending?.cancel()
        pending = nil
        guard let hover else {
            guard popover != nil else { return endWatching() }
            pending = Task { [weak self] in
                try? await Task.sleep(for: Self.grace)
                guard !Task.isCancelled else { return }
                self?.dismiss()
            }
            return
        }
        watchForInput()
        let delay = popover == nil ? Self.delay : Self.nextDelay
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let preview = LinkPreview(repo: hover.repo, number: hover.number, model: model)
            // What the app has is read first, so that the card comes whole.
            if !preview.needsFetch { await preview.load() }
            guard let self, !Task.isCancelled else { return }
            pending = nil
            show(preview, for: hover)
        }
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        popover?.close()
        popover = nil
        endWatching()
    }

    private func show(_ preview: LinkPreview, for hover: LinkHover) {
        guard let window = hover.webView.window, window.isVisible, hover.webView.alphaValue > 0 else { return dismiss() }
        let isNext = popover != nil
        popover?.animates = false
        popover?.close()
        let content = CardLayout(minWidth: Self.widths.lowerBound, maxWidth: Self.widths.upperBound) {
            LinkPreviewCard(preview: preview)
        }
        .environment(preview.model)
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = !isNext
        popover.contentViewController = host
        self.popover = popover
        // Below the link, or above it where there is no room.
        popover.show(relativeTo: hover.rect, of: hover.webView, preferredEdge: hover.webView.isFlipped ? .maxY : .minY)
        host.view.window?.ignoresMouseEvents = true
        if preview.needsFetch { Task { await preview.load() } }
    }

    private func watchForInput() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated { self?.dismiss() }
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    private func endWatching() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }
}
