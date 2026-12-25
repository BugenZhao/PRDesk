import SwiftUI

// What the Mac's `ComposerCard` and the iPad's and iPhone's `ComposerSheet` are made of. Their looks
// are each app's own; what they do is `ComposerSession`.

extension View {
    /// Has the session hold this item's draft, and render its preview.
    func composes(_ session: ComposerSession, about item: Item) -> some View {
        modifier(ComposerWork(session: session, item: item))
    }

    /// Asks before closing the item, from the view this is on.
    func confirmsClosing(_ session: ComposerSession, item: Item, onDone: (() -> Void)? = nil) -> some View {
        modifier(CloseConfirmation(session: session, item: item, onDone: onDone))
    }
}

private struct ComposerWork: ViewModifier {
    @Environment(AppModel.self) private var model
    let session: ComposerSession
    let item: Item

    func body(content: Content) -> some View {
        content
            .onChange(of: item, initial: true) { session.begin(item, model: model) }
            .onChange(of: session.text) { session.save(model: model) }
            .onChange(of: session.isPreviewing) { session.renderPreview(model: model) }
    }
}

private struct CloseConfirmation: ViewModifier {
    @Environment(AppModel.self) private var model
    let session: ComposerSession
    let item: Item
    let onDone: (() -> Void)?

    func body(content: Content) -> some View {
        content.confirmationDialog(
            Text(verbatim: "Close #\(item.number)?"),
            isPresented: Binding(get: { session.pendingClose != nil }, set: { if !$0 { session.pendingClose = nil } }),
            titleVisibility: .visible,
            presenting: session.pendingClose
        ) { pending in
            Button(session.isEmpty ? "Close" : "Close with Comment", role: .destructive) {
                session.close(reason: pending.reason, model: model, then: onDone)
            }
        } message: { pending in
            Text(message(pending.reason))
        }
    }

    private func message(_ reason: CloseReason?) -> String {
        let what = switch reason {
        case nil: "The pull request will be closed"
        case .completed: "The issue will be closed as completed"
        case .notPlanned: "The issue will be closed as not planned"
        }
        let message = session.isEmpty ? "\(what)." : "\(what), after posting your comment."
        // The agent reads a closed staging PR as a no (SPEC §3.2): for an adoption, as leaving the
        // PR to its author.
        guard item.isParityStaging else { return message }
        if let number = Parity.adoptedNumber(item.headRef) {
            return "\(message) The parity agent stops adopting #\(number) and leaves it to its author."
        }
        return "\(message) The parity agent records the item as an accepted divergence."
    }
}

/// The text, with no ground of its own.
struct ComposerEditor: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: ComposerSession
    let item: Item
    let detail: ItemDetail
    let placeholder: String
    /// Grows with the text from `minLines` to this, then scrolls; nil to fill what there is.
    var maxHeight: CGFloat?
    var minLines = 1
    var focused: FocusState<Bool>.Binding
    /// The height the text takes, wrapped at the editor's width.
    @State private var textHeight: CGFloat = 0

    /// The text view's insets around the text: the line fragment padding on the sides, and the
    /// container inset above and below (none on the Mac, 8 points on iOS).
    #if os(macOS)
        static let insets = EdgeInsets(top: 0, leading: 5, bottom: 0, trailing: 5)
    #else
        static let insets = EdgeInsets(top: 8, leading: 5, bottom: 8, trailing: 5)
    #endif

    private var height: CGFloat? { maxHeight.map { min($0, textHeight + Self.insets.top + Self.insets.bottom) } }

    var body: some View {
        TextEditor(text: $session.text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .focused(focused)
            // An explicit height that follows the text, so the editor's own sizing can never feed
            // into the window's minimum size. The text is measured by a hidden copy behind it, which
            // takes no part in the layout.
            .background(alignment: .topLeading) { if maxHeight != nil { measure } }
            .frame(minHeight: height, maxHeight: height ?? .infinity)
            .overlay(alignment: .topLeading) {
                if session.text.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(.tertiaryText)
                        .padding(Self.insets)
                        .allowsHitTesting(false)
                }
            }
            .completesMentions(of: Mentions.people(item: item, detail: detail, viewer: model.viewer))
    }

    /// The text as the editor wraps it, and the least lines; a trailing newline still takes a line, as
    /// in the editor.
    private var measure: some View {
        ZStack(alignment: .topLeading) {
            Text(String(repeating: "\n", count: minLines - 1) + " ")
            Text(session.text.isEmpty || session.text.hasSuffix("\n") ? session.text + " " : session.text)
        }
        .font(.body)
        .padding(.leading, Self.insets.leading)
        .padding(.trailing, Self.insets.trailing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .hidden()
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
    }
}

/// The text as GitHub will show it, in the editor's place.
struct ComposerPreview: View {
    /// A page of text. (Not an eye, which the user finds unpleasant to look at; `doc.richtext` is muddy
    /// at the Mac's size.)
    static let symbol = "text.page"

    let session: ComposerSession

    var body: some View {
        ScrollView {
            if let html = session.previewHTML {
                HTMLBodyView(id: "preview-\(html.hashValue)", html: html)
                    .padding(.horizontal, ComposerEditor.insets.leading)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }
}

/// Closing, in a menu apart from what sends the text: it is done to the item. PRs close outright;
/// issues ask why, as on GitHub.
struct CloseMenuItems: View {
    let session: ComposerSession
    let item: Item

    var body: some View {
        if item.kind == .pullRequest {
            Button("Close Pull Request…", systemImage: "xmark.circle", role: .destructive) { session.pendingClose = .init() }
        } else {
            Button("Close as Completed…", systemImage: "checkmark.circle", role: .destructive) {
                session.pendingClose = .init(reason: .completed)
            }
            Button("Close as Not Planned…", systemImage: "slash.circle", role: .destructive) {
                session.pendingClose = .init(reason: .notPlanned)
            }
        }
    }
}

/// On a PR the parity agent adopted and promoted, fills in the comment it drafted for the viewer to
/// post (SPEC §3.2), until one is posted.
struct DraftedCommentButton<Label: View>: View {
    @Environment(AppModel.self) private var model
    let session: ComposerSession
    let item: Item
    let onLoaded: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        if item.isOpen, let adoption = model.adoption(of: item), adoption.upstream?.id == item.id, adoption.isPromoted,
           model.awaitsDraftedComment(item)
        {
            Button { session.loadDraftedComment(adoption, model: model, then: onLoaded) } label: { label }
                .disabled(!session.isEmpty || session.isBusy)
                .help(Text(verbatim: session.isEmpty
                        ? "Fill in the comment the parity agent drafted in #\(adoption.staging.number)"
                        : "Clear the text to fill in the comment the parity agent drafted"))
        }
    }
}

extension AppModel {
    /// The viewer can approve it or request changes.
    func canReview(_ item: Item) -> Bool {
        item.kind == .pullRequest && item.isOpen && !sameLogin(item.author, viewer)
    }
}
