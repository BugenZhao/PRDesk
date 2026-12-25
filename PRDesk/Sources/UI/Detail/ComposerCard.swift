import SwiftUI

/// The composer under the conversation, as wide as its cards: one row until it is written in, then
/// the text with a row of controls under it, on one card. Commenting is its one prominent button;
/// the verdicts are beside it, and closing is apart, in a menu.
struct ComposerCard: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: ComposerSession
    let item: Item
    let detail: ItemDetail
    /// The most the text takes before it scrolls.
    let maxTextHeight: CGFloat
    @FocusState private var focused: Bool
    /// The keyboard is here, or was as the mouse was pressed elsewhere.
    @State private var isActive = false

    private var isOpen: Bool { isActive || !session.text.isEmpty || session.isPreviewing || session.error != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                text
                if !isOpen {
                    spinner
                    draftedCommentButton
                    moreMenu
                    verdictButton
                }
            }
            if isOpen { controls }
        }
        .controlSize(.small)
        // The text begins where the cards' does.
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .padding(.vertical, isOpen ? 8 : 6)
        .composerGround(focused: focused)
        .composes(session, about: item)
        .confirmsClosing(session, item: item)
        .onChange(of: model.composerFocusRequest) {
            session.isPreviewing = false
            focused = true
        }
        .onChange(of: focused) {
            guard !focused else { return isActive = true }
            Task {
                // Folded at the press, it moved the end of the page from under a click on it.
                while NSEvent.pressedMouseButtons != 0 { try? await Task.sleep(for: .milliseconds(30)) }
                if !focused { isActive = false }
            }
        }
    }

    @ViewBuilder private var text: some View {
        if session.isPreviewing {
            ComposerPreview(session: session).frame(height: min(maxTextHeight, 160))
        } else {
            ComposerEditor(
                session: session, item: item, detail: detail,
                placeholder: model.canReview(item) ? "Comment or review…" : "Comment…",
                maxHeight: maxTextHeight, minLines: isOpen ? 2 : 1, focused: $focused
            )
        }
    }

    /// Quiet at the leading end what isn't sending; at the trailing end what is.
    private var controls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Toggle("Preview", systemImage: ComposerPreview.symbol, isOn: $session.isPreviewing)
                    .toggleStyle(.button)
                    .disabled(session.isEmpty)
                    .help("Preview")
                draftedCommentButton
                moreMenu
            }
            .buttonStyle(.accessoryBar)
            .labelStyle(.iconOnly)
            // The first symbol in line with the text, its button's own margin outside.
            .padding(.leading, -2)
            if let error = session.error {
                Text(error).foregroundStyle(.red).lineLimit(1).truncationMode(.tail).help(error)
            }
            Spacer(minLength: 0)
            spinner
            verdictButton
            // Not a menu's own action: macOS draws a button with a menu gray, prominent or not.
            Button("Comment") { send(.comment) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .fixedSize()
                .disabled(!session.canSend(.comment))
                .help("Comment (⌘↩)")
        }
    }

    private var draftedCommentButton: some View {
        DraftedCommentButton(session: session, item: item) { focused = true } label: {
            Label("Drafted Comment", systemImage: "text.quote")
        }
        .buttonStyle(.accessoryBar)
        .labelStyle(.iconOnly)
    }

    @ViewBuilder private var spinner: some View {
        if session.isBusy { ProgressView().controlSize(.small) }
    }

    @ViewBuilder private var moreMenu: some View {
        if item.isOpen {
            Menu("More", systemImage: "ellipsis") { CloseMenuItems(session: session, item: item) }
                .menuStyle(.button)
                .buttonStyle(.accessoryBar)
                .menuIndicator(.hidden)
                .labelStyle(.iconOnly)
                .fixedSize()
                .disabled(session.isBusy)
                .help("Close, posting the text as a comment first")
        }
    }

    /// Approving, and its opposite in the menu.
    @ViewBuilder private var verdictButton: some View {
        if model.canReview(item) {
            Menu("Approve") {
                Button("Request Changes") { send(.requestChanges) }
                    .disabled(!session.canSend(.requestChanges))
            } primaryAction: { send(.approve) }
                .menuStyle(.button)
                .fixedSize()
                .disabled(session.isBusy)
                .help("Approve, with the text as the review's comment. The menu requests changes, which needs a comment")
        }
    }

    private func send(_ submission: Submission) { session.send(submission, model: model) }
}

extension View {
    /// What the Mac's text is written on: the composer's card, and a note's field.
    func composerGround(focused: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return background(Color.textBackground, in: shape)
            .overlay(shape.strokeBorder(focused ? Color.accentColor.opacity(0.6) : Color.separator, lineWidth: 1))
    }
}
