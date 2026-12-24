import SwiftUI

/// The model's errors as alerts, and the send sheet for Grok Bot requests that wait on the viewer.
struct ModelAlerts: ViewModifier {
    @Environment(AppModel.self) private var model
    /// Request Review › Other…'s field.
    @State private var reviewerLogin = ""

    func body(content: Content) -> some View {
        content
            .alert(
                "GitHub not updated",
                isPresented: Binding(get: { model.writeError != nil }, set: { if !$0 { model.writeError = nil } }),
                actions: { Button("OK") {} },
                message: { Text(model.writeError ?? "") }
            )
            .alert(
                "Grok Bot not reached",
                isPresented: Binding(get: { model.botError != nil }, set: { if !$0 { model.botError = nil } }),
                actions: { Button("OK") {} },
                message: { Text(model.botError ?? "") }
            )
            .alert(
                "Not opened",
                isPresented: Binding(get: { model.linkError != nil }, set: { if !$0 { model.linkError = nil } }),
                actions: { Button("OK") {} },
                message: { Text(model.linkError ?? "") }
            )
            #if os(macOS)
            .alert(
                "Not opened in Zed",
                isPresented: Binding(get: { model.zedError != nil }, set: { if !$0 { model.zedError = nil } }),
                actions: { Button("OK") {} },
                message: { Text(model.zedError ?? "") }
            )
            #endif
            .alert(
                model.requestTrip?.isPause == true ? "GitHub requests stopped" : "A repeating request stopped",
                isPresented: Binding(get: { model.requestTrip != nil }, set: { if !$0 { model.requestTrip = nil } }),
                presenting: model.requestTrip,
                actions: { trip in
                    if trip.isPause {
                        Button("Resume") { model.resumeRequests() }
                        Button("Keep Stopped", role: .cancel) {}
                    } else {
                        Button("OK") {}
                    }
                },
                message: { trip in Text(trip.message) }
            )
            .alert(
                "Request Review",
                isPresented: Binding(get: { model.reviewerPrompt != nil }, set: { if !$0 { model.reviewerPrompt = nil } }),
                presenting: model.reviewerPrompt,
                actions: { ids in
                    TextField("GitHub login", text: $reviewerLogin)
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    #endif
                    Button("Request") {
                        model.askForReview(by: reviewerLogin, on: ids)
                        reviewerLogin = ""
                    }
                    Button("Cancel", role: .cancel) { reviewerLogin = "" }
                },
                message: { ids in
                    Text("Whom to ask to review \(ids.count == 1 ? "this pull request" : "these \(ids.count) pull requests"), in their GitHub inbox. They join the people Request Review offers.")
                }
            )
            .sheet(item: Binding(get: { model.pendingBotSend }, set: { model.pendingBotSend = $0 })) { pending in
                BotSendSheet(pending: pending)
            }
    }
}
