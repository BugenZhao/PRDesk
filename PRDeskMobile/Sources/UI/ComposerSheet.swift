import SwiftUI

/// The composer, written as a new message in Mail is, of the system's own controls (as
/// `BotSendSheet`): what it will be sent as over the text, and Send in the bar. A sheet on a phone, a
/// popover at its button on an iPad, beside what is answered. Put away it leaves the text as the
/// item's draft.
struct ComposerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Bindable var session: ComposerSession
    let item: Item
    let detail: ItemDetail
    /// A comment each time it opens, so that a verdict is always one just picked.
    @State private var submission = Submission.comment
    @FocusState private var focused: Bool
    @ScaledMetric private var iconSize: CGFloat = 24

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if model.canReview(item) {
                    Picker("Send as", selection: $submission) {
                        Text("Comment").tag(Submission.comment)
                        Text("Approve").tag(Submission.approve)
                        Text("Request Changes").tag(Submission.requestChanges)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .disabled(session.isBusy)
                }
                if let error = session.error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.vertical, 4)
                }
                text
                    // With the text view's own 5 points, in line with the picker.
                    .padding(.horizontal, 11)
            }
            // Not the system's bar at a sheet's foot, which stays under the keyboard.
            .safeAreaBar(edge: .bottom) { tools }
            .navigationTitle(model.canReview(item) ? "Review" : "Comment")
            .navigationSubtitle(Text(verbatim: "#\(item.number)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .composes(session, about: item)
        .onAppear {
            session.reopen()
            focused = true
        }
        .onChange(of: model.canReview(item)) { _, canReview in if !canReview { submission = .comment } }
    }

    @ViewBuilder private var text: some View {
        if session.isPreviewing {
            ComposerPreview(session: session).padding(.top, 8)
        } else {
            ComposerEditor(
                session: session, item: item, detail: detail,
                placeholder: submission == .approve ? "Comment (optional)" : "Comment", focused: $focused
            )
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        ToolbarItem(placement: .confirmationAction) {
            if session.isBusy {
                ProgressView()
            } else {
                Button("Send", role: .confirm) {
                    session.send(submission, model: model) { dismiss() }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!session.canSend(submission))
            }
        }
    }

    /// What isn't sending, over the keyboard.
    private var tools: some View {
        HStack {
            Button {
                session.isPreviewing.toggle()
                // The editor comes back with the keyboard it had.
                if !session.isPreviewing { focused = true }
            } label: { icon(session.isPreviewing ? ComposerPreview.symbol + ".fill" : ComposerPreview.symbol) }
                .accessibilityLabel("Preview")
                .disabled(session.isEmpty)
            DraftedCommentButton(session: session, item: item) { focused = true } label: { icon("text.quote") }
                .accessibilityLabel("Drafted Comment")
            Spacer()
            if item.isOpen {
                Menu { CloseMenuItems(session: session, item: item) } label: { icon("ellipsis") }
                    .accessibilityLabel("More")
                    .disabled(session.isBusy)
                    .confirmsClosing(session, item: item) { dismiss() }
            }
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: min(iconSize, 32) * 0.7, weight: .medium))
            .frame(width: min(iconSize, 32), height: min(iconSize, 32))
    }
}
