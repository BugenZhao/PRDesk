import SwiftUI

/// Sends items to a Grok Bot with an optional note, as a new message is written in Mail: the
/// request between cancel and send in the bar, the item, and the note over all the rest. All of it
/// the system's own controls (the Mac has a panel of its own). Shown for every merge, for re-sends,
/// and where a note is asked for (SPEC §3.3).
struct BotSendSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let pending: PendingBotSend
    @State private var note = ""
    @FocusState private var noteFocused: Bool

    var body: some View {
        let excess = pending.excess(note: note)
        NavigationStack {
            VStack(alignment: .leading) {
                items
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                Divider()
                TextEditor(text: $note)
                    .scrollContentBackground(.hidden)
                    .focused($noteFocused)
                    .overlay(alignment: .topLeading) {
                        if note.isEmpty {
                            // Where the text view begins its text.
                            Text("Note (optional)")
                                .foregroundStyle(.tertiaryText)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                    }
                    // With the text view's own 5 points, in line with the item.
                    .padding(.horizontal, 11)
                if let excess {
                    Text(PendingBotSend.excessMessage(excess))
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal)
                }
            }
            // Coming back from the list of items too.
            .onAppear { noteFocused = true }
            .navigationTitle(pending.request.title)
            .navigationSubtitle(recipient)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(pending.sendTitle, role: .confirm) {
                        model.sendToBot(pending.request, items: pending.items, note: note)
                        dismiss()
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(excess != nil)
                }
            }
        }
    }

    /// Several take the room of one, or they would push the note under the keyboard: the whole
    /// list is a page further.
    @ViewBuilder private var items: some View {
        if pending.items.count == 1 {
            SentItemRow(item: pending.items[0])
        } else {
            NavigationLink {
                List(pending.items, id: \.id) { SentItemRow(item: $0) }
                    .listStyle(.plain)
                    .navigationTitle("\(pending.items.count) items")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(pending.items.count) items")
                        Text(verbatim: pending.items.map { "#\($0.number)" }.joined(separator: ", "))
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                    // The system draws one only in a list's rows.
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiaryText)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    /// The bot, and whether it was sent these before: under the title, which a long button leaves
    /// little room on a phone.
    private var recipient: String {
        let again = pending.resends == 0 ? "" : pending.resends == pending.items.count ? " · again" : " · \(pending.resends) again"
        return "to \(pending.request.botName)\(again)"
    }
}

/// An item to send: its state and title, and under it its number and who wrote it.
private struct SentItemRow: View {
    @Environment(AppModel.self) private var model
    let item: Item

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(itemTitle: item.title, shortenedTags: false, codeFont: .body.monospaced(), tagStyle: .secondaryText)
                    .lineLimit(2)
                Text(verbatim: "#\(item.number) · \(item.author ?? "ghost")")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondaryText)
            }
        } icon: {
            StateIconView(item: item, size: 18, isMerging: model.isMerging(item))
        }
    }
}
