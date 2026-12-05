import SwiftUI

/// The people offered under Request Review in the row menus (`AppModel.reviewers`), for Settings.
struct ReviewersSection: View {
    @Environment(AppModel.self) private var model
    @State private var newLogin = ""

    var body: some View {
        Section {
            ForEach(model.reviewers, id: \.self) { login in
                HStack {
                    Text(login)
                    Spacer()
                    Button("Remove \(login)", systemImage: "minus.circle") {
                        model.removeReviewer(login)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }
            TextField("Add a GitHub login", text: $newLogin)
                .onSubmit {
                    model.addReviewer(newLogin)
                    newLogin = ""
                }
            #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            #endif
        } header: {
            Text("Request Review")
        } footer: {
            Text("The people a row's menu offers to ask for a review, in their GitHub inbox; anyone who can read the repository, triage included. Until they review, the Review column shows an hourglass where no review is; an Inferact colleague who can't push then shows as a 👍 or 👎. Their approval puts a PR from Triage or Tray on Desk (the Mac does it). With a badges repository, the list is kept there too (\(BadgeShare.directory)/\(ReviewerShare.fileName)), one for all your devices.")
                .foregroundStyle(.secondaryText)
        }
    }
}
