import SwiftUI

/// What holding a row shows above its menu: what the row has no room for (`ItemCard`), with the
/// author's profile a button in the menu under it. Only what the list already has: holding a row
/// costs no request.
struct ItemPreview: View {
    let row: ItemRow
    let model: AppModel
    let maxWidth: CGFloat

    var body: some View {
        PreviewFrame(maxWidth: maxWidth) { ItemCard(row: row) }
            .environment(model)
    }
}

/// A card as the preview of a context menu.
///
/// The card is as wide as its content asks (its longest line, a long title's on one line), from
/// `minWidth` up to `maxWidth`, the widest the system shows a preview at its own size; past
/// that a title wraps. Where the card is still larger than the system lets a preview be, UIKit
/// shrinks its frame (both ways by one factor) while SwiftUI laid the card out in that frame,
/// cut at every side (seen beside the detail on an iPad: 436 × 255 shown in 343 × 200): the
/// card keeps its size and is scaled down with the frame instead.
struct PreviewFrame<Content: View>: View {
    let maxWidth: CGFloat
    @ViewBuilder let content: Content
    /// The card's width as laid out, which the frame the system gives is compared with.
    @State private var cardWidth: CGFloat = 0

    private static var minWidth: CGFloat { 300 }

    var body: some View {
        CardLayout(minWidth: min(Self.minWidth, maxWidth), maxWidth: maxWidth) {
            content.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
        }
        .visualEffect { [cardWidth] content, proxy in
            content.scaleEffect(cardWidth > 0 ? min(1, proxy.size.width / cardWidth) : 1, anchor: .topLeading)
        }
    }
}
