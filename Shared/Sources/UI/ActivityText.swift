import SwiftUI

/// What a write says of itself; the step it is at, for work of several; and how long it has taken
/// once that is over three seconds (then in all, once it is done), so that a slow one is seen to be
/// going on.
struct ActivityText: View {
    let activity: AppModel.Activity

    var body: some View {
        TimelineView(.periodic(from: activity.startedAt, by: 1)) { context in
            HStack(spacing: 5) {
                Text(activity.text)
                if let step = activity.stepShown(at: context.date) {
                    Text(step)
                        .foregroundStyle(.secondaryText)
                        .monospacedDigit()
                }
                if let seconds = activity.secondsShown(at: context.date) {
                    Text("\(seconds) s")
                        .foregroundStyle(.secondaryText)
                        .monospacedDigit()
                        // The words give way first.
                        .layoutPriority(1)
                }
            }
        }
    }
}
