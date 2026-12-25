import SwiftUI

/// What is being written about the item shown, and its way out. The window's (`DetailPages`), so on
/// the Mac the pane and the focus have the same text, and a write on its way outlives the sheet it
/// was sent from.
@MainActor
@Observable
final class ComposerSession {
    struct PendingClose: Equatable {
        /// Nil for a PR.
        var reason: CloseReason?
    }

    var text = ""
    var isPreviewing = false
    private(set) var previewHTML: String?
    private(set) var error: String?
    /// The close waiting for confirmation.
    var pendingClose: PendingClose?
    /// The item whose draft `text` holds, and the one everything here is done to: never one a view
    /// brings along with what it asks for. A ⌘↩ just after a change of item was seen sending the new
    /// item's text to the one before, whose button SwiftUI still had.
    private(set) var item: Item?
    /// The composer is there to say what went wrong. On iOS not once its sheet is put away.
    @ObservationIgnored var isInSight = true
    /// The items something is on its way for: another may be shown before it is through.
    private var busy: Set<Item.ID> = []

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isEmpty: Bool { trimmed.isEmpty }
    var isBusy: Bool { item.map { busy.contains($0.id) } ?? false }

    /// An approval needs no words.
    func canSend(_ submission: Submission) -> Bool { !isBusy && (!isEmpty || submission == .approve) }

    /// Loads the draft only when it really is another item: reassigning `text` while typing would
    /// reset the cursor.
    func begin(_ item: Item, model: AppModel) {
        let isSame = isAbout(item)
        self.item = item
        guard !isSame else { return }
        text = model.draft(for: item.id)
        isPreviewing = false
        error = nil
        pendingClose = nil
    }

    func save(model: AppModel) {
        if let item { model.setDraft(text, for: item.id) }
    }

    private func isAbout(_ item: Item) -> Bool { self.item?.id == item.id }

    /// Back to the text, and to no error: as a composer opens.
    func reopen() {
        isPreviewing = false
        error = nil
    }

    func renderPreview(model: AppModel) {
        guard isPreviewing, let item else { return }
        previewHTML = nil
        let source = trimmed
        Task {
            let html: String
            do {
                html = try await model.renderMarkdown(source, in: item)
            } catch {
                html = "<p><em>Preview failed: \(error.localizedDescription)</em></p>"
            }
            if isAbout(item), trimmed == source { previewHTML = html }
        }
    }

    func send(_ submission: Submission, model: AppModel, then done: (() -> Void)? = nil) {
        guard canSend(submission), let item else { return }
        let body = trimmed
        perform(on: item, model: model, then: done) { try await model.submit(submission, body: body, on: item) }
    }

    func close(reason: CloseReason?, model: AppModel, then done: (() -> Void)? = nil) {
        guard !isBusy, let item else { return }
        let body = trimmed
        perform(on: item, model: model, then: done) { try await model.close(item, reason: reason, comment: body) }
    }

    private func perform(
        on item: Item, model: AppModel, then done: (() -> Void)?, _ write: @escaping @MainActor () async throws -> Void
    ) {
        busy.insert(item.id)
        error = nil
        Task {
            do {
                try await write()
                if isAbout(item) {
                    text = ""
                    isPreviewing = false
                    done?()
                }
            } catch {
                // Empty where the comment went out and closing then failed: not to be sent twice.
                if isAbout(item), model.draft(for: item.id).isEmpty { text = "" }
                if isAbout(item), isInSight {
                    self.error = error.localizedDescription
                } else {
                    model.writeError = "Couldn't send to #\(item.number): \(error.localizedDescription)"
                }
            }
            busy.remove(item.id)
        }
    }

    /// Fills in the comment the parity agent drafted for the viewer to post (SPEC §3.2).
    func loadDraftedComment(_ adoption: Parity.Adoption, model: AppModel, then done: @escaping () -> Void) {
        guard !isBusy, let item else { return }
        busy.insert(item.id)
        error = nil
        Task {
            do {
                let comment = try await model.draftedComment(for: adoption)
                if isAbout(item) {
                    if let comment {
                        if isEmpty {
                            text = comment
                            isPreviewing = false
                            done()
                        }
                    } else {
                        error = "#\(adoption.staging.number) has no drafted comment"
                    }
                }
            } catch {
                if isAbout(item) { self.error = error.localizedDescription }
            }
            busy.remove(item.id)
        }
    }
}
