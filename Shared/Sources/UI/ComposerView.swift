import SwiftUI

/// Markdown composer under the conversation: comment, close (with the text as a comment), or (on
/// PRs) approve / request changes.
struct ComposerView: View {
    @Environment(AppModel.self) private var model
    let item: Item
    let detail: ItemDetail
    /// In a column beside the conversation, narrow and as tall as the window, rather than under it.
    var isColumn = false
    /// Folds the composer away, where it can be (the iPad's card); the text stays as the draft.
    var onDismiss: (() -> Void)?

    @State private var text = ""
    @State private var previewHTML: String?
    @State private var isPreviewing = false
    @State private var sending: Submission?
    @State private var isClosing = false
    /// The close waiting for confirmation; its reason is nil for a PR.
    @State private var pendingClose: PendingClose?
    @State private var error: String?
    @State private var isLoadingDraftedComment = false
    /// The height the text takes, wrapped at the editor's width.
    @State private var textHeight: CGFloat = 0
    /// The item whose draft `text` holds.
    @State private var draftItemID: Item.ID?
    @FocusState private var focused: Bool

    private struct PendingClose: Equatable {
        var reason: CloseReason?
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isBusy: Bool { sending != nil || isClosing || isLoadingDraftedComment }
    private var closeTitle: String { trimmed.isEmpty ? "Close" : "Close with comment" }

    /// The text view's insets around the text: the line fragment padding on the sides, and the
    /// container inset above and below (none on the Mac, 8 points on iOS).
    #if os(macOS)
        private static let textInsets = EdgeInsets(top: 0, leading: 5, bottom: 0, trailing: 5)
    #else
        private static let textInsets = EdgeInsets(top: 8, leading: 5, bottom: 8, trailing: 5)
    #endif

    /// Grows with the text as it wraps, from three lines to about twelve, then scrolls; in a column
    /// from about eight to what the column has.
    private var editorHeight: CGFloat {
        let height = textHeight + Self.textInsets.top + Self.textInsets.bottom + 8
        return isColumn ? max(140, height) : min(210, max(54, height))
    }
    /// In a column the least is little, or a long text would hold the window at its height.
    private var leastHeight: CGFloat { isColumn ? 54 : editorHeight }
    private var isAuthor: Bool { sameLogin(item.author, model.viewer) }

    /// The buttons' labels, of one height whatever they hold, so a row of them is one size: the
    /// symbols in a square (a chevron and an eye are not the same shape), the words as tall.
    private static let labelSize: CGFloat = 22
    private static func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .medium))
            .frame(width: labelSize, height: labelSize)
    }

    private static func title(_ text: LocalizedStringKey) -> some View {
        #if os(iOS)
            Text(text).frame(height: labelSize)
        #else
            Text(text)
        #endif
    }

    private var placeholder: String {
        #if os(macOS)
            item.kind == .pullRequest ? "Comment or review (Markdown, ⌘↩ to comment)" : "Comment (Markdown, ⌘↩ to send)"
        #else
            item.kind == .pullRequest ? "Comment or review (Markdown)" : "Comment (Markdown)"
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isPreviewing {
                ScrollView {
                    if let previewHTML {
                        HTMLBodyView(id: "preview-\(item.id)-\(previewHTML.hashValue)", html: previewHTML)
                            .padding(6)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .frame(minHeight: isColumn ? 54 : 110, maxHeight: isColumn ? max(editorHeight, 240) : 110)
                .editorGround(focused: false)
            } else {
                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    // An explicit height that follows the text, so the editor's own sizing can
                    // never feed into the window's minimum size. The text is measured by a hidden
                    // copy behind it, which takes no part in the layout.
                    .background(alignment: .topLeading) { textMeasure }
                    .frame(minHeight: leastHeight, maxHeight: editorHeight)
                    .padding(4)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(placeholder)
                                .foregroundStyle(.tertiaryText)
                                .padding(.leading, 4 + Self.textInsets.leading)
                                .padding(.top, 4 + Self.textInsets.top)
                                .allowsHitTesting(false)
                        }
                    }
                    .editorGround(focused: focused)
                    .completesMentions(of: Mentions.people(item: item, detail: detail, viewer: model.viewer))
            }

            HStack(spacing: 8) {
                options
                if !isColumn { failure }
                Spacer(minLength: 0)
                spinner
                if isColumn {
                    submissionMenu
                } else {
                    refusals
                    submissions
                }
            }
            #if os(iOS)
                // The system's own glass buttons, with the labels it gives them, on the
                // composer's card.
                .buttonStyle(.glass)
            #else
                .controlSize(isColumn ? .regular : .small)
            #endif
            if isColumn { failure }
        }
        #if os(iOS)
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 10)
        #else
            .padding(8)
        #endif
        // From the column's top, where what is read begins, down as the text grows.
        .frame(maxHeight: isColumn ? .infinity : nil, alignment: .top)
        // Load the draft only when the item really changes: reassigning `text` while typing
        // would reset the cursor.
        .task(id: item.id) {
            guard draftItemID != item.id else { return }
            draftItemID = item.id
            text = model.draft(for: item.id)
            isPreviewing = false
            error = nil
        }
        .onChange(of: text) {
            if draftItemID == item.id { model.setDraft(text, for: item.id) }
        }
        .onChange(of: isPreviewing) { renderPreview() }
        .onChange(of: model.composerFocusRequest) {
            isPreviewing = false
            focused = true
        }
        .confirmationDialog(
            "Close #\(item.number)?",
            isPresented: Binding(get: { pendingClose != nil }, set: { if !$0 { pendingClose = nil } }),
            presenting: pendingClose
        ) { pending in
            Button(closeTitle, role: .destructive) { close(reason: pending.reason) }
        } message: { pending in
            Text(closeMessage(pending.reason))
        }
    }

    /// What is done with the text before it is sent.
    @ViewBuilder private var options: some View {
        #if os(iOS)
            if let onDismiss {
                Button(action: onDismiss) { Self.icon("chevron.down") }
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Hide Composer")
            }
            // A glass button like its neighbors; the symbol says whether it is on.
            Button { isPreviewing.toggle() } label: { Self.icon(isPreviewing ? "eye.fill" : "eye") }
                .buttonBorderShape(.circle)
                .accessibilityLabel("Preview")
                .disabled(trimmed.isEmpty)
        #else
            let preview = Toggle("Preview", systemImage: "eye", isOn: $isPreviewing)
                .toggleStyle(.button)
                .disabled(trimmed.isEmpty)
            if isColumn { preview.labelStyle(.iconOnly).help("Preview") } else { preview.labelStyle(.titleOnly) }
        #endif
        draftedCommentButton
    }

    @ViewBuilder private var failure: some View {
        if let error {
            Text(error)
                .foregroundStyle(.red)
                .lineLimit(2)
                .help(error)
        }
    }

    @ViewBuilder private var spinner: some View {
        if isBusy { ProgressView().controlSize(.small) }
    }

    /// Closing, and requesting changes: in a menu on iOS, where not every button fits.
    @ViewBuilder private var refusals: some View {
        if item.isOpen {
            #if os(iOS)
                Menu { refusalButtons } label: { Self.icon("ellipsis") }
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("More")
                    .disabled(isBusy)
            #else
                closeButton
                if canReview { requestChangesButton }
            #endif
        }
    }

    @ViewBuilder private var refusalButtons: some View {
        if canReview { requestChangesButton }
        closeButton
    }

    private var requestChangesButton: some View {
        Button("Request changes") { send(.requestChanges) }
            .disabled(trimmed.isEmpty || isBusy)
            .help("Submit a review requesting changes; needs a comment")
    }

    private var approveButton: some View {
        Button { send(.approve) } label: { Self.title("Approve") }
            .disabled(isBusy)
            .help("Submit an approving review, with the text as its comment")
    }

    private var canReview: Bool { item.kind == .pullRequest && item.isOpen && !isAuthor }

    /// Everything in one button, for a column: a click comments, its menu has the rest. With nothing
    /// written there is nothing to click for, and all of it is the menu's.
    @ViewBuilder private var submissionMenu: some View {
        let isEmpty = trimmed.isEmpty
        Group {
            if isEmpty {
                Menu("Comment") { otherSubmissions }
            } else {
                Menu("Comment") { otherSubmissions } primaryAction: { send(.comment) }
                    .background {
                        // A menu's own action takes no key.
                        Button("Comment") { send(.comment) }
                            .keyboardShortcut(.return, modifiers: .command)
                            .hidden()
                    }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.borderedProminent)
        .fixedSize()
        .disabled(isBusy || isEmpty && !item.isOpen)
        .help(isEmpty ? "Approve or close" : "Comment (⌘↩); its menu has the reviews and closing")
    }

    @ViewBuilder private var otherSubmissions: some View {
        if canReview {
            approveButton
            requestChangesButton
            Divider()
        }
        if item.isOpen { closeButton }
    }

    @ViewBuilder private var submissions: some View {
        if canReview { approveButton }
        Button { send(.comment) } label: { Self.title("Comment") }
            .keyboardShortcut(.return, modifiers: .command)
            #if os(iOS)
                .buttonStyle(.glassProminent)
            #else
                .buttonStyle(.borderedProminent)
            #endif
            .disabled(trimmed.isEmpty || isBusy)
    }

    /// The text as the editor wraps it; a trailing newline still takes a line, as in the editor.
    private var textMeasure: some View {
        Text(text.isEmpty || text.hasSuffix("\n") ? text + " " : text)
            .font(.body)
            .padding(.leading, Self.textInsets.leading)
            .padding(.trailing, Self.textInsets.trailing)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
    }

    /// On a PR the parity agent adopted and promoted, fills in the comment it drafted for the viewer
    /// to post (SPEC §3.2), until one is posted.
    @ViewBuilder private var draftedCommentButton: some View {
        if item.isOpen, let adoption = model.adoption(of: item), adoption.upstream?.id == item.id, adoption.isPromoted,
           model.awaitsDraftedComment(item)
        {
            // The bar is full with the review buttons; the tooltip names it.
            Button("Drafted Comment", systemImage: "text.quote") { loadDraftedComment(adoption) }
                .labelStyle(.iconOnly)
                .disabled(!trimmed.isEmpty || isBusy)
                .help(trimmed.isEmpty
                    ? "Fill in the comment the parity agent drafted in #\(adoption.staging.number)"
                    : "Clear the text to fill in the comment the parity agent drafted")
        }
    }

    private func loadDraftedComment(_ adoption: Parity.Adoption) {
        isLoadingDraftedComment = true
        error = nil
        Task {
            do {
                if let comment = try await model.draftedComment(for: adoption) {
                    if trimmed.isEmpty {
                        text = comment
                        isPreviewing = false
                        focused = true
                    }
                } else {
                    error = "#\(adoption.staging.number) has no drafted comment"
                }
            } catch {
                self.error = error.localizedDescription
            }
            isLoadingDraftedComment = false
        }
    }

    /// PRs close outright; issues ask why, as on GitHub.
    @ViewBuilder private var closeButton: some View {
        if item.kind == .pullRequest {
            Button(closeTitle) { pendingClose = PendingClose(reason: nil) }
                .disabled(isBusy)
                .help("Close the pull request, posting the text as a comment first")
        } else {
            Menu(closeTitle) {
                Button("Close as completed") { pendingClose = PendingClose(reason: .completed) }
                Button("Close as not planned") { pendingClose = PendingClose(reason: .notPlanned) }
            }
            .fixedSize(horizontal: true, vertical: false)
            .disabled(isBusy)
            .help("Close the issue, posting the text as a comment first")
        }
    }

    private func closeMessage(_ reason: CloseReason?) -> String {
        let what = switch reason {
        case nil: "The pull request will be closed"
        case .completed: "The issue will be closed as completed"
        case .notPlanned: "The issue will be closed as not planned"
        }
        let message = trimmed.isEmpty ? "\(what)." : "\(what), after posting your comment."
        // The agent reads a closed staging PR as a no (SPEC §3.2): for an adoption, as leaving the
        // PR to its author.
        guard item.isParityStaging else { return message }
        if let number = Parity.adoptedNumber(item.headRef) {
            return "\(message) The parity agent stops adopting #\(number) and leaves it to its author."
        }
        return "\(message) The parity agent records the item as an accepted divergence."
    }

    private func close(reason: CloseReason?) {
        let body = trimmed
        isClosing = true
        error = nil
        Task {
            do {
                try await model.close(item, detail: detail, reason: reason, comment: body)
                text = ""
                isPreviewing = false
                onDismiss?()
            } catch {
                self.error = error.localizedDescription
            }
            isClosing = false
        }
    }

    private func renderPreview() {
        guard isPreviewing else { return }
        previewHTML = nil
        let source = trimmed
        Task {
            do {
                previewHTML = try await model.renderMarkdown(source, in: item)
            } catch {
                previewHTML = "<p><em>Preview failed: \(error.localizedDescription)</em></p>"
            }
        }
    }

    private func send(_ submission: Submission) {
        let body = trimmed
        sending = submission
        error = nil
        Task {
            do {
                try await model.submit(submission, body: body, item: item, detail: detail)
                text = ""
                isPreviewing = false
                onDismiss?()
            } catch {
                self.error = error.localizedDescription
            }
            sending = nil
        }
    }
}

private extension View {
    /// What the text is written on: a bordered field on the Mac. On the iPad the composer is one
    /// card of glass and the text lies on it directly.
    @ViewBuilder func editorGround(focused: Bool) -> some View {
        #if os(macOS)
            background(Color.textBackground, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? Color.accentColor.opacity(0.6) : Color.separator, lineWidth: 1))
        #else
            self
        #endif
    }
}
