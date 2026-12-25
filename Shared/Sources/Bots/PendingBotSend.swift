import Foundation

/// A send to a Grok Bot waiting in the send sheet: every merge, any request the items were
/// already sent with, and any the viewer asked to add a note to. Each app has a sheet of its own
/// (`BotSendSheet`); what both go by is here.
struct PendingBotSend: Identifiable {
    let id = UUID()
    var request: BotRequest
    var items: [Item]
    /// How many of `items` were sent with this request before.
    var resends: Int

    /// Without a webhook the phone hands the message to Grok Bot as a draft, sent from there.
    var sendTitle: String {
        GrokBot.sendsDirectly(request) ? "Send" : "Open in Grok Bot"
    }

    /// How much too long the message is, as it would go out with `note`.
    func excess(note: String) -> Int? {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return GrokBot.excess(of: GrokBot.message(request, items: items, note: note.isEmpty ? nil : note), for: request)
    }

    static func excessMessage(_ excess: Int) -> String {
        "\(excess) characters too long for a draft in Grok Bot: shorten the note, send fewer items, or set the bot's webhook in Settings."
    }
}
