import SwiftUI

/// The list's width as far as its rows go by it (a step, `RowDensity.step`), and its way from one
/// to another (`ListTransition`): what its rows show at one end only comes or goes bit by bit,
/// rather than as the width passes a step.
///
/// On the way the rows are the wider end's, so nothing is put in or taken out, and only the small
/// views that read `share` are made again with every frame.
@MainActor @Observable
final class ListWidth {
    private struct Ends {
        let from: RowDensity
        let to: RowDensity
    }

    private var ends: Ends?
    private var settled: CGFloat = 0
    /// The step as it is just now, on the way too, and as it last was as a sidebar (whose width the
    /// split view decides): read by no view, so a step passed on the way makes nothing anew.
    @ObservationIgnored private var measured: CGFloat = 0
    @ObservationIgnored private(set) var sidebarStep = RowDensity.step(460)

    /// How far along its way it is, from 0 to 1, and how wide.
    private var progress: CGFloat = 0
    private var width: CGFloat = 0
    /// The width the list itself keeps on the way, the wider end's: what is past its column's edge
    /// is clipped. Resized, it sizes every cell again for every frame, most of what a frame has.
    private(set) var heldWidth: CGFloat?
    /// How much narrower than that the rows' contents are, which go by the width on the way.
    var inset: CGFloat { heldWidth.map { max(0, $0 - width) } ?? 0 }

    /// What the rows are made for; zero until it is measured.
    var step: CGFloat { ends.map { max($0.from.listWidth, $0.to.listWidth) } ?? settled }

    func measure(_ step: CGFloat, isSidebar: Bool) {
        measured = step
        guard ends == nil else { return }
        settled = step
        if isSidebar { sidebarStep = step }
    }

    func begin(to step: CGFloat) {
        progress = 0
        ends = Ends(
            from: RowDensity(listWidth: settled, prefersTwoLines: false),
            to: RowDensity(listWidth: step, prefersTwoLines: false)
        )
        settled = step
    }

    func hold(_ width: CGFloat) { heldWidth = width }

    func place(_ progress: CGFloat, width: CGFloat) {
        self.progress = progress
        self.width = width
    }

    func end() {
        guard ends != nil else { return }
        ends = nil
        heldWidth = nil
        // Should it have ended at another width than it was to.
        if measured > 0 { settled = measured }
    }

    /// On the way between a width that shows it and one that doesn't.
    func changes(_ part: KeyPath<RowDensity, Bool>) -> Bool {
        ends.map { $0.from[keyPath: part] != $0.to[keyPath: part] } ?? false
    }

    /// How much of it shows, of a part the wider end has: all of it unless it changes.
    func share(of part: KeyPath<RowDensity, Bool>) -> CGFloat {
        guard let ends, changes(part) else { return 1 }
        return ends.to[keyPath: part] ? progress : 1 - progress
    }

    /// How two texts in one place take turns, the wider rows' at a share of 1: each is whole or not
    /// there for most of the way, as two over each other read as neither, and nothing is a hole.
    static func fade(_ share: CGFloat) -> (narrow: CGFloat, wide: CGFloat) {
        func ramp(_ value: CGFloat) -> CGFloat { min(1, max(0, value * 5)) }
        return (ramp(0.55 - share), ramp(share - 0.4))
    }
}

extension View {
    /// What is in a row, or over the rows, as wide as the list is on its way (`ListWidth.inset`).
    func movesWithList() -> some View { modifier(MoveInset()) }
}

/// The list at the width it keeps on its way (`ListWidth.heldWidth`), from its column's leading edge.
struct HeldWidth: ViewModifier {
    @Environment(ListWidth.self) private var listWidth

    func body(content: Content) -> some View {
        content
            .frame(width: listWidth.heldWidth)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

private struct MoveInset: ViewModifier {
    @Environment(ListWidth.self) private var listWidth

    func body(content: Content) -> some View {
        content.padding(.trailing, listWidth.inset)
    }
}

/// A part of a row that only one end's rows have, the wider's unless it says otherwise: on the way
/// as much of it as shows, clipped from its far side, and fading where nothing of it stays. The room between it and its
/// neighbor (`gap`) comes with it, so the stack it is in has no spacing of its own there.
struct Reveal<Content: View>: View {
    @Environment(ListWidth.self) private var listWidth
    let part: KeyPath<RowDensity, Bool>
    var isNarrower = false
    /// How much of its width stays, for what the narrower rows have of it (or in its place: `fades`).
    var floor: CGFloat = 0
    var fades = false
    var gap: CGFloat = 0
    /// The side it stays at; the gap is on the other.
    var anchor: HorizontalAlignment = .leading
    @ViewBuilder let content: Content

    var body: some View {
        let whole = listWidth.share(of: part)
        let share = isNarrower ? 1 - whole : whole
        RevealLayout(share: share, floor: floor, isTrailing: anchor == .trailing) { content }
            .clipped()
            .opacity(floor > 0 && !fades ? 1 : share)
            .padding(anchor == .trailing ? .leading : .trailing, gap * share)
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
    /// How far along, `ListWidth.share`.
    let share: CGFloat
    @ViewBuilder let narrow: Narrow
    @ViewBuilder let wide: Wide

    var body: some View {
        MorphLayout(share: share) {
            narrow.opacity(ListWidth.fade(share).narrow)
            wide.opacity(ListWidth.fade(share).wide)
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
