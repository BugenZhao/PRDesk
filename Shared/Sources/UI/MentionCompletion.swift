import SwiftUI

#if os(macOS)
    private typealias TextView = NSTextView
#else
    private typealias TextView = UITextView
#endif

extension View {
    /// Completes an @ in this text editor with one of `people`, as the system's own predictions
    /// show: the rest of the name in gray after the caret, taken with Tab or the space bar, the arrows
    /// going to the next who fits. (The system's predictions themselves can't be given words.)
    func completesMentions(of people: [String]) -> some View { modifier(MentionCompletion(people: people)) }
}

private struct MentionCompletion: ViewModifier {
    let people: [String]
    @State private var ghost = MentionGhost()

    func body(content: Content) -> some View {
        content
            .background(TextViewFinder(ghost: ghost, people: people))
        #if os(iOS)
            // A keyboard's, where there is one. (On the Mac the text view has the keys before SwiftUI:
            // `MentionGhost.watchKeys`.)
            .onKeyPress(keys: [.tab, .downArrow, .upArrow, .escape], phases: [.down, .repeat]) { press in
                guard press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return .ignored }
                let isTaken = switch press.key {
                case .tab: ghost.accept()
                case .downArrow: ghost.move(1)
                case .upArrow: ghost.move(-1)
                default: ghost.dismiss()
                }
                return isTaken ? .handled : .ignored
            }
        #endif
    }
}

/// The gray rest of a name, in the text view of a `TextEditor`.
@MainActor
private final class MentionGhost: NSObject {
    var people: [String] = []
    private weak var textView: TextView?
    private var observations: [Any] = []

    /// What shows: whose name, for which @.
    private struct Offer {
        var start: Int
        var name: String
        var matches: [String]
        var index = 0
        var login: String { matches[index] }
    }

    private var offer: Offer?
    /// The @ whose offer was sent away.
    private var dismissed: Int?
    private var isUpdateDue = false

    #if os(macOS)
        private let label = GhostView()
        private var keyMonitor: Any?

        /// While a name shows, its keys are taken before the text view has them.
        private func watchKeys(_ isShown: Bool) {
            if !isShown {
                if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
                keyMonitor = nil
            } else if keyMonitor == nil {
                keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    MainActor.assumeIsolated { self?.takes(event) == true } ? nil : event
                }
            }
        }

        private func takes(_ event: NSEvent) -> Bool {
            guard let textView, event.window === textView.window, Self.caret(in: textView) != nil,
                  event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
            return switch event.specialKey {
            case .tab: accept()
            case .downArrow: move(1)
            case .upArrow: move(-1)
            default: event.keyCode == 53 ? dismiss() : false // Escape has no name here.
            }
        }
    #else
        private let label = UILabel()
    #endif

    func attach(_ textView: TextView?) {
        guard let textView, textView !== self.textView else { return }
        self.textView = textView
        let center = NotificationCenter.default
        #if os(macOS)
            observations = [NSText.didChangeNotification, NSTextView.didChangeSelectionNotification].map { name in
                center.addObserver(forName: name, object: textView, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.setNeedsUpdate() }
                }
            }
        #else
            label.isUserInteractionEnabled = true
            label.gestureRecognizers = [UITapGestureRecognizer(target: self, action: #selector(tapped))]
            observations = [
                center.addObserver(forName: UITextView.textDidChangeNotification, object: textView, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated {
                        // At once: with the next key already typed, the caret ended up before it.
                        if self?.acceptBySpace() != true { self?.setNeedsUpdate() }
                    }
                },
                textView.observe(\.selectedTextRange) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.setNeedsUpdate() }
                },
            ]
        #endif
    }

    /// Once the text view is done with the change, and its layout is that of the new text.
    private func setNeedsUpdate() {
        guard !isUpdateDue else { return }
        isUpdateDue = true
        DispatchQueue.main.async { [self] in
            isUpdateDue = false
            update()
        }
    }

    private func update() {
        guard let textView, let caret = Self.caret(in: textView) else { return show(nil) }
        let text = Self.text(of: textView)
        if acceptBySpace() { return }
        guard let typed = Mentions.typed(in: text, caret: caret) else {
            dismissed = nil
            return show(nil)
        }
        guard dismissed != typed.start else { return show(nil) }
        let matches = Mentions.matches(typed.name, in: people)
        guard !matches.isEmpty else { return show(nil) }
        // Whoever shows stays for as long as they fit: the likeliest, or the one the arrows went to.
        let index = offer.flatMap { $0.start == typed.start ? matches.firstIndex(of: $0.login) : nil } ?? 0
        show(Offer(start: typed.start, name: typed.name, matches: matches, index: index))
    }

    /// The space bar takes what shows, as it does a prediction of the system's. Seen by the text: a
    /// phone's keyboard presses no keys, and an input method has its own use for them.
    private func acceptBySpace() -> Bool {
        // By the name as it is now: keys that come fast are ahead of what shows.
        guard let offer, let textView, let caret = Self.caret(in: textView), caret > offer.start + 1,
              let typed = Self.string(Self.text(of: textView), offer.start + 1, caret), typed.last == " ",
              offer.login.lowercased().hasPrefix(typed.dropLast().lowercased()) else { return false }
        show(nil)
        replace(offer.start, caret, with: offer.login)
        return true
    }

    func accept() -> Bool {
        guard let offer, let textView, let caret = Self.caret(in: textView) else { return false }
        show(nil)
        replace(offer.start, caret, with: offer.login)
        return true
    }

    func move(_ step: Int) -> Bool {
        guard var offer, offer.matches.count > 1 else { return false }
        offer.index = (offer.index + step + offer.matches.count) % offer.matches.count
        show(offer)
        return true
    }

    func dismiss() -> Bool {
        guard let offer else { return false }
        dismissed = offer.start
        show(nil)
        return true
    }

    /// The editor is going: nothing is left watching the keys.
    func hide() { show(nil) }

    @objc private func tapped() { _ = accept() }

    /// As typed, so it can be undone and the editor's binding hears of it.
    private func replace(_ start: Int, _ end: Int, with login: String) {
        guard let textView else { return }
        let range = NSRange(location: start, length: end - start)
        #if os(macOS)
            textView.breakUndoCoalescing() // Undone by itself, not with all that was typed before it.
            textView.insertText("@\(login) ", replacementRange: range)
        #else
            guard let from = textView.position(from: textView.beginningOfDocument, offset: range.location),
                  let to = textView.position(from: from, offset: range.length),
                  let range = textView.textRange(from: from, to: to) else { return }
            textView.replace(range, withText: "@\(login) ")
        #endif
    }

    /// Where typing goes, if it goes here; nil while an input method composes.
    private static func caret(in textView: TextView) -> Int? {
        #if os(macOS)
            let range = textView.selectedRange()
            guard textView.window?.firstResponder === textView, !textView.hasMarkedText(), range.length == 0 else { return nil }
        #else
            let range = textView.selectedRange
            guard textView.isFirstResponder, textView.markedTextRange == nil, range.length == 0 else { return nil }
        #endif
        return range.location
    }

    private static func text(of textView: TextView) -> String {
        #if os(macOS)
            textView.string
        #else
            textView.text
        #endif
    }

    private static func string(_ text: String, _ start: Int, _ end: Int) -> String? {
        let string = text as NSString
        guard start <= end, end <= string.length else { return nil }
        return string.substring(with: NSRange(location: start, length: end - start))
    }

    private func show(_ offer: Offer?) {
        self.offer = offer
        #if os(macOS)
            watchKeys(offer != nil)
        #endif
        guard let offer, let textView, let caret = Self.caret(in: textView) else { return label.removeFromSuperview() }
        let rest = String(offer.login.dropFirst(offer.name.count))
        #if os(macOS)
            guard let window = textView.window else { return label.removeFromSuperview() }
            let onScreen = textView.firstRect(forCharacterRange: NSRange(location: caret, length: 0), actualRange: nil)
            let place = textView.convert(window.convertFromScreen(onScreen), from: nil)
            label.text = NSAttributedString(string: rest, attributes: [
                .font: textView.font ?? .preferredFont(forTextStyle: .body), .foregroundColor: NSColor.tertiaryLabelColor,
            ])
            let size = label.text.size()
            label.frame = CGRect(x: place.minX, y: place.minY, width: min(ceil(size.width), textView.bounds.maxX - place.minX), height: max(place.height, ceil(size.height)))
            label.needsDisplay = true
        #else
            guard let position = textView.position(from: textView.beginningOfDocument, offset: caret) else { return label.removeFromSuperview() }
            let place = textView.caretRect(for: position)
            label.text = rest
            label.font = textView.font ?? .preferredFont(forTextStyle: .body)
            label.textColor = UIColor(.tertiaryText)
            let size = label.intrinsicContentSize
            label.frame = CGRect(x: place.maxX, y: place.midY - size.height / 2, width: min(size.width, textView.bounds.maxX - place.maxX), height: size.height)
        #endif
        if label.superview !== textView { textView.addSubview(label) }
    }
}

#if os(macOS)
    /// Draws the text at its own corner, where a label would be a few points in. Clicks go to the
    /// text under it.
    private final class GhostView: NSView {
        @objc var text = NSAttributedString()
        override var isFlipped: Bool { true }
        override func draw(_: NSRect) { text.draw(with: bounds, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]) }
        override func hitTest(_: NSPoint) -> NSView? { nil }
    }

    private struct TextViewFinder: NSViewRepresentable {
        let ghost: MentionGhost
        let people: [String]

        func makeNSView(context _: Context) -> Finder { Finder(ghost: ghost) }
        func updateNSView(_: Finder, context _: Context) { ghost.people = people }

        final class Finder: NSView {
            let ghost: MentionGhost

            init(ghost: MentionGhost) {
                self.ghost = ghost
                super.init(frame: .zero)
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) { fatalError() }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if window == nil { ghost.hide() }
                // The editor itself may come into the window after what is behind it.
                DispatchQueue.main.async { [weak self] in
                    guard let self, window != nil else { return }
                    ghost.attach(nearest(to: self, NSTextView.self, parent: \.superview, children: \.subviews) { $0.isEditable && !$0.isFieldEditor })
                }
            }
        }
    }
#else
    private struct TextViewFinder: UIViewRepresentable {
        let ghost: MentionGhost
        let people: [String]

        func makeUIView(context _: Context) -> Finder { Finder(ghost: ghost) }
        func updateUIView(_: Finder, context _: Context) { ghost.people = people }

        final class Finder: UIView {
            let ghost: MentionGhost

            init(ghost: MentionGhost) {
                self.ghost = ghost
                super.init(frame: .zero)
                isUserInteractionEnabled = false
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) { fatalError() }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                DispatchQueue.main.async { [weak self] in
                    guard let self, window != nil else { return }
                    ghost.attach(nearest(to: self, UITextView.self, parent: \.superview, children: \.subviews) { $0.isEditable })
                }
            }
        }
    }
#endif

/// The view of a kind that shares the closest ancestor with `view`.
@MainActor
private func nearest<Base: AnyObject, Found>(
    to view: Base, _: Found.Type, parent: (Base) -> Base?, children: (Base) -> [Base], where fits: (Found) -> Bool
) -> Found? {
    func find(in view: Base) -> Found? {
        if let found = view as? Found, fits(found) { return found }
        for child in children(view) { if let found = find(in: child) { return found } }
        return nil
    }
    var ancestor = parent(view)
    for _ in 0 ..< 8 {
        guard let here = ancestor else { return nil }
        if let found = find(in: here) { return found }
        ancestor = parent(here)
    }
    return nil
}
