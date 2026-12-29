import SwiftUI

/// The write to GitHub the viewer just made, over the foot of the detail: on its way, then done
/// for a few seconds, in the words of the Mac's status bar. A failure takes it away, and is an
/// alert. Touches go through it to the page.
///
/// A view of its own, so a write redraws only this.
struct WriteStatus: View {
    @Environment(AppModel.self) private var model
    let isShown: Bool

    var body: some View {
        // Here while empty, so that it comes and goes with the transition.
        ZStack {
            if isShown, let activity = model.activity {
                capsule(activity).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.activity?.id)
        .animation(.snappy(duration: 0.25), value: model.activity?.isDone)
        .animation(.snappy(duration: 0.25), value: isShown)
        .allowsHitTesting(false)
        .onChange(of: model.writesDone) {
            if let activity = model.activity, activity.isDone {
                AccessibilityNotification.Announcement("\(activity.text), done").post()
            }
        }
    }

    private func capsule(_ activity: AppModel.Activity) -> some View {
        HStack(spacing: 8) {
            // One square for both, so the words stay where they are.
            ZStack {
                if activity.isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.green)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.primary)
                        .transition(.opacity)
                }
            }
            .frame(width: 20, height: 20)
            ActivityText(activity: activity)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .padding(.vertical, 10)
        // Tinted toward the ground: it lies over text, which plain glass lets through.
        .glassEffect(.regular.tint(Color(uiColor: .tertiarySystemBackground).opacity(0.8)), in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

/// A write through, or failed, is felt, wherever it was made: on an iPhone, as an iPad has
/// nothing to feel it by.
struct WriteHaptics: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Color.clear
            .sensoryFeedback(.success, trigger: model.writesDone)
            .sensoryFeedback(.error, trigger: model.writesFailed)
            .accessibilityHidden(true)
    }
}
