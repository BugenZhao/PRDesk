import SwiftUI

/// The list on its way from one width to another (`ListTransition`): what its rows show at one
/// end only comes or goes bit by bit, rather than as the width passes a step.
///
/// Meanwhile the rows are the wider end's, so nothing is put in or taken out on the way, and only
/// the small views that read `share` are made again with every frame.
@MainActor @Observable
final class RowMove {
    private struct Ends {
        let from: RowDensity
        let to: RowDensity
    }

    private var ends: Ends?
    /// How far along it is, from 0 to 1.
    private(set) var progress: CGFloat = 0
    /// The width the list itself keeps meanwhile, the wider end's: what is past its column's edge
    /// is clipped. Resized, it sizes every cell again for every frame, most of what a frame has.
    private(set) var heldWidth: CGFloat?
    /// How much narrower than that the rows' contents are, which go by the width on the way.
    private(set) var inset: CGFloat = 0

    var isMoving: Bool { ends != nil }

    /// What the rows are made for meanwhile: the wider end.
    var density: RowDensity? {
        ends.map { $0.from.listWidth > $0.to.listWidth ? $0.from : $0.to }
    }

    func begin(from: RowDensity, to: RowDensity) {
        progress = 0
        ends = Ends(from: from, to: to)
    }

    func hold(_ width: CGFloat) { heldWidth = width }

    func place(_ progress: CGFloat, width: CGFloat) {
        self.progress = progress
        inset = max(0, (heldWidth ?? width) - width)
    }

    func end() {
        guard ends != nil else { return }
        ends = nil
        heldWidth = nil
        inset = 0
    }

    /// Only one of the two ends shows it.
    func changes(_ part: KeyPath<RowDensity, Bool>) -> Bool {
        ends.map { $0.from[keyPath: part] != $0.to[keyPath: part] } ?? false
    }

    /// How much of it shows, of a part the wider end has: all of it when nothing moves.
    func share(of part: KeyPath<RowDensity, Bool>) -> CGFloat {
        guard let ends, ends.from[keyPath: part] != ends.to[keyPath: part] else { return 1 }
        return ends.to[keyPath: part] ? progress : 1 - progress
    }
}

extension View {
    /// What is in a row, or over the rows, as wide as the list is on its way (`RowMove.inset`).
    func movesWithList() -> some View { modifier(MoveInset()) }
}

/// The list at the width it keeps on its way (`RowMove.heldWidth`), from its column's leading edge.
struct HeldWidth: ViewModifier {
    @Environment(RowMove.self) private var move

    func body(content: Content) -> some View {
        content
            .frame(width: move.heldWidth)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

private struct MoveInset: ViewModifier {
    @Environment(RowMove.self) private var move

    func body(content: Content) -> some View {
        content.padding(.trailing, move.inset)
    }
}

/// A part of a row that the wider rows have, as much of it as shows on the way: clipped, and
/// fading with it unless it keeps a part of its width (`floor`). The room after it (`gap`) comes
/// with it.
struct Reveal<Content: View>: View {
    @Environment(RowMove.self) private var move
    let part: KeyPath<RowDensity, Bool>
    var floor: CGFloat = 0
    var gap: CGFloat = 0
    var anchor: HorizontalAlignment = .leading
    @ViewBuilder let content: Content

    var body: some View {
        let share = move.share(of: part)
        RevealLayout(share: share, floor: floor, isTrailing: anchor == .trailing) { content }
            .clipped()
            .opacity(floor > 0 ? 1 : share)
            .padding(.trailing, gap * share)
    }
}

/// Its one view at a share of its width.
private struct RevealLayout: Layout {
    let share: CGFloat
    let floor: CGFloat
    let isTrailing: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let size = subviews.first?.sizeThatFits(.unspecified) else { return .zero }
        return CGSize(width: min(floor, size.width) + max(0, size.width - floor) * share, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        let point = CGPoint(x: isTrailing ? bounds.maxX : bounds.minX, y: bounds.midY)
        view.place(at: point, anchor: isTrailing ? .trailing : .leading, proposal: .unspecified)
    }
}

/// What the narrower rows show in the place of what the wider ones do, one fading into the other
/// as the width goes from one's to the other's.
struct Morph<Narrow: View, Wide: View>: View {
    /// How far along, `RowMove.share`.
    let share: CGFloat
    @ViewBuilder let narrow: Narrow
    @ViewBuilder let wide: Wide

    var body: some View {
        MorphLayout(share: share) {
            // Each is there alone for most of the way: two words over each other read as neither.
            narrow.opacity(1 - 2 * share)
            wide.opacity(2 * share)
        }
        .clipped()
    }
}

private struct MorphLayout: Layout {
    let share: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        guard sizes.count == 2 else { return sizes.first ?? .zero }
        let width = sizes[0].width + (sizes[1].width - sizes[0].width) * share
        return CGSize(width: min(width, proposal.width ?? width), height: max(sizes[0].height, sizes[1].height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            view.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        }
    }
}
