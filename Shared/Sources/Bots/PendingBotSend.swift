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
    /// Nothing goes out without the bot's webhook. Looked up once, as the sheet opens: it is in the
    /// Keychain.
    let hasWebhook: Bool

    init(request: BotRequest, items: [Item], resends: Int) {
        self.request = request
        self.items = items
        self.resends = resends
        hasWebhook = BotHook.stored(for: request.role) != nil
    }

    /// Said under the note where there is no webhook, and Send is off.
    var missingWebhook: String { "Set \(request.botName)'s webhook in Settings to send." }
}
