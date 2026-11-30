import SwiftUI

/// The card for a link to an item: its `ItemCard`, or until it has been fetched, its number.
struct LinkPreviewCard: View {
    @Environment(AppModel.self) private var model
    let preview: LinkPreview

    var body: some View {
        if let item = preview.item {
            ItemCard(row: model.row(for: item), excerpt: preview.excerpt)
        } else {
            HStack(spacing: 8) {
                if preview.failure == nil {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Text(verbatim: preview.repo == SyncEngine.repo.lowercased() ? "#\(preview.number)" : "\(preview.repo)#\(preview.number)")
                    .monospacedDigit()
                Text(preview.failure ?? "Loading…")
                    .foregroundStyle(.secondaryText)
                    .lineLimit(3)
                Spacer(minLength: 0)
            }
            .font(.callout)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
