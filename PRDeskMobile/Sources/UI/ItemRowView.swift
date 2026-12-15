import SwiftUI

/// The widths of a row's fixed columns, shared with the titles over them so both line up. They
/// grow with the text size.
struct RowColumns {
    static let spacing: CGFloat = 6
    static let trailingInset: CGFloat = 10

    let density: RowDensity
    let scale: CGFloat

    /// The unread dot, or the stack's rail (two lanes fit).
    var marker: CGFloat { StackRailShape.width + 6 }
    var number: CGFloat { 48 * scale }
    /// Fits "Engine", the widest of its names.
    var area: CGFloat { 40 * scale }
    /// The picture, the login and marks of trust.
    var author: CGFloat { 150 * scale }
    var avatar: CGFloat { 18 * scale }
    /// In the Parity tab, the other end of the pair: its icon and number.
    var link: CGFloat { 62 * scale }
    var review: CGFloat { 16 * scale }
    var turn: CGFloat { 42 * scale }
    var ci: CGFloat { 12 * scale }
    /// Fits "+8888" and "−8888".
    var size: CGFloat { 86 * scale }
    /// A time. A little wider where there are two of them side by side, so the arrow of the
    /// one sorted by, which hangs before its name, stays clear of the other's.
    var updated: CGFloat { density.showsAge ? 36 * scale : narrowUpdated }
    var narrowUpdated: CGFloat { 30 * scale }
    var height: CGFloat { (density.usesTwoLines ? 50 : 36) * scale }
}

/// A row of the list: the Mac's columns, as many as the width has room for (`RowDensity`). One
/// line on an iPad, beside the detail or at full width; on a phone the title gets its own line.
struct ItemRowView: View {
    @Environment(AppModel.self) private var model
    let row: ItemRow
    let density: RowDensity
    let isParity: Bool
    @ScaledMetric(relativeTo: .subheadline) private var scale: CGFloat = 1

    private var item: Item { row.item }
    private var columns: RowColumns { RowColumns(density: density, scale: scale) }

    /// Closed items and drafts recede, as in the Mac list; the unread dot stays.
    private var fade: Double { !item.isOpen ? 0.55 : item.isDraft ? 0.6 : 1 }

    var body: some View {
        let columns = columns
        HStack(spacing: RowColumns.spacing) {
            marker.column(columns.marker)
            Group {
                if density.usesTwoLines {
                    twoLineCells(columns)
                } else {
                    lineCells(columns)
                }
            }
            .opacity(fade)
        }
        // Said, or the system makes what has no color of its own white in a chosen row, which it
        // takes for one on the accent color: here a row keeps its own ground.
        .foregroundStyle(Color.primary)
        .padding(.trailing, RowColumns.trailingInset)
        .frame(minHeight: columns.height)
        .contentShape(Rectangle())
    }

    // MARK: Layouts

    @ViewBuilder
    private func lineCells(_ columns: RowColumns) -> some View {
        // A column that comes and goes with the width (`Reveal`) has its spacing in it.
        HStack(spacing: 0) {
            if density.showsNumber {
                Reveal(part: \.showsNumber, gap: RowColumns.spacing) {
                    Text(String(item.number))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondaryText)
                        .frame(width: columns.number, alignment: .leading)
                }
            }
            if density.showsArea, !isParity {
                Reveal(part: \.showsArea, gap: RowColumns.spacing) {
                    area.column(columns.area, alignment: .leading)
                }
            }
            TitleLine(wakeIsEvent: row.wakeIsLatestEvent) {
                titleCell(showsEvent: true, showsWake: false)
            } wake: {
                // VoiceOver reads the event, room to see it or not (as it does a title cut short),
                // and that says the same.
                wakeTag.accessibilityHidden(density.showsNotes && row.wakeIsLatestEvent)
            } comment: {
                if density.showsNotes { comment }
            } event: {
                if density.showsNotes { summary }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if isParity {
            if density.showsAuthorName {
                Reveal(part: \.showsAuthorName, floor: columns.link) { link.column(columns.author, alignment: .leading) }
            } else {
                link.column(columns.link, alignment: .leading)
            }
        } else if density.showsAuthorName {
            Reveal(part: \.showsAuthorName, floor: columns.avatar) { author.column(columns.author, alignment: .leading) }
        } else {
            AvatarView(login: item.author, size: columns.avatar)
        }
        review.column(columns.review)
        turn.column(columns.turn, alignment: .leading)
        HStack(spacing: 0) {
            ci.column(columns.ci)
            if density.showsSize {
                Reveal(part: \.showsSize, gap: RowColumns.spacing, anchor: .trailing) {
                    size.column(columns.size, alignment: .trailing)
                }
            }
            if density.showsAge {
                Reveal(part: \.showsAge, gap: RowColumns.spacing, anchor: .trailing) {
                    Text(item.createdAt.compactAge())
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondaryText)
                        .lineLimit(1)
                        .frame(width: columns.updated, alignment: .trailing)
                }
            }
        }
        if density.showsAge {
            Reveal(part: \.showsAge, floor: columns.narrowUpdated, anchor: .trailing) {
                time(saysTurn: false).frame(width: columns.updated, alignment: .trailing)
            }
        } else {
            time(saysTurn: false).frame(width: columns.updated, alignment: .trailing)
        }
    }

    /// `showsEvent`: the row shows the latest event too, which stands for the wake's tag when
    /// it is what woke the item (`ItemRow.wakeIsLatestEvent`).
    @ViewBuilder
    private func titleCell(showsEvent: Bool, showsWake: Bool = true) -> some View {
        stateIcon
        HStack(spacing: 0) {
            areaTag
            title
        }
        .layoutPriority(1)
        tags
        if showsWake, !(showsEvent && row.wakeIsLatestEvent) { wakeTag }
    }

    /// The latest event's color: the wake's purple when it is what woke the item, as faint as
    /// the gray it takes the place of.
    private var eventStyle: AnyShapeStyle {
        row.wakeIsLatestEvent ? AnyShapeStyle(Color.purple.opacity(0.55)) : .tertiaryText
    }

    /// The title on the first line with the time, which also says whose turn it is; under it who
    /// and what happened, then the size and the marks, which keep their columns so they line up
    /// down the list.
    private func twoLineCells(_ columns: RowColumns) -> some View {
        // In the Parity tab, an adopted PR's author in place of the agent's or the viewer's name,
        // as the Mac's Link column shows their face.
        let person = isParity ? Parity.outsideAuthor(of: row, viewer: model.viewer) ?? item.author : item.author
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                titleCell(showsEvent: secondLineIsEvent)
                HStack(spacing: 0) {
                    if density.showsNotes, row.comment != nil {
                        // The narrower rows have the Comment in the second line, not the event the
                        // wake's tag gives way to.
                        if secondLineIsEvent, row.wakeIsLatestEvent {
                            NarrowerOnly(part: \.showsNotes) { wakeTag }
                        }
                        Reveal(part: \.showsNotes, gap: 5) { HStack(spacing: 5) { comment } }
                    }
                    Spacer(minLength: 0)
                }
                time(saysTurn: true)
            }
            HStack(spacing: 5) {
                HStack(spacing: 0) {
                    if density.showsNumber {
                        Reveal(part: \.showsNumber, gap: 5) {
                            Text("#\(String(item.number))").monospacedDigit()
                        }
                    }
                    AvatarView(login: person, size: 15 * scale)
                }
                Text(person ?? "ghost")
                    .lineLimit(1)
                    .layoutPriority(1)
                BadgeIcons(login: person, size: 12 * scale)
                if isParity { link }
                if let comment = row.comment, density.showsNotes {
                    SecondLineNote(comment: comment, event: event, eventStyle: eventStyle)
                } else if let text = secondLineNote {
                    Text(text).foregroundStyle(secondLineIsEvent ? eventStyle : .tertiaryText).lineLimit(1)
                }
                Spacer(minLength: 0)
                // The size at its own width, ahead of the two marks in their columns: a list
                // beside the detail or on a phone is never wide enough for the one-line rows'
                // Size column. No word for whose turn it is here (the time says it): words of
                // three widths kept the sizes from lining up.
                size.fixedSize().padding(.trailing, 4)
                review.column(columns.review)
                ci.column(columns.ci)
            }
            .font(.caption)
            .foregroundStyle(.secondaryText)
        }
        .padding(.vertical, 6)
    }

    /// Under the title: the latest event, or the board's Comment where the first line has no
    /// room for it.
    private var secondLineNote: String? {
        if !density.showsNotes, let comment = row.comment { return comment }
        return event
    }

    private var event: String? {
        // Right after the author's name, what the author did needs no "author" before it.
        guard let summary = row.insight.summaryByAuthor ?? row.insight.summary else { return nil }
        return row.insight.summaryAt.map { "\(summary) \($0.compactAge())" } ?? summary
    }

    /// The second line's note is the latest event, not the Comment in its place.
    private var secondLineIsEvent: Bool {
        (density.showsNotes || row.comment == nil) && row.insight.summary != nil
    }

    // MARK: Cells

    /// The unread dot; on a stack's rail the node is the dot, gray when read (the title's icon
    /// already shows the state), hollow for a draft.
    @ViewBuilder private var marker: some View {
        let isUnread = row.showsUnread
        if let rail = row.rail {
            StackRailView(
                rail: rail, color: isUnread ? .accentColor : .secondaryText,
                hollow: !isUnread && item.isOpen && item.isDraft
            )
            .padding(.leading, 6)
        } else {
            Circle()
                .fill(Color.accentColor)
                .frame(width: StackRailShape.nodeSize, height: StackRailShape.nodeSize)
                .opacity(isUnread ? 1 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 6)
        }
    }

    /// The title with its tags dimmed, shortened beside the detail and on a phone, where room is
    /// short.
    private var title: some View {
        RowTitle(title: item.title, area: hasAreaColumn ? nil : row.area, movingArea: hasAreaColumn ? row.area : nil, showsFullTags: density.showsFullTags)
            .font(.subheadline)
            .fontWeight(row.insight.isUnread ? .semibold : .regular)
            .lineLimit(1)
            .truncationMode(.tail)
            .layoutPriority(1)
    }

    private var hasAreaColumn: Bool { isParity || density.showsArea && !density.usesTwoLines }

    /// The area, in a column: one that is outside is as good as none, but said.
    @ViewBuilder private var area: some View {
        if let area = row.area {
            Text(area.columnText)
                .font(.caption)
                .foregroundStyle(area.tag == nil ? .tertiaryText : .secondaryText)
                .lineLimit(1)
                .accessibilityLabel(area.name)
        }
    }

    /// The area before the title, in the place of the title's tags it stands for, where there is
    /// no column for it.
    @ViewBuilder private var areaTag: some View {
        if let area = row.area, let tag = area.tag, !isParity {
            let chip = AreaTag(text: tag, scale: scale)
                .fontWeight(row.insight.isUnread ? .semibold : .regular)
                // Clear of the mark in the state icon's corner.
                .padding(.leading, 1)
                .accessibilityElement()
                .accessibilityLabel(area.name)
            if !hasAreaColumn {
                chip.padding(.trailing, 5)
            } else {
                NarrowerOnly(part: \.showsArea) { chip }
            }
        }
    }

    /// The state icon, marked in its corner for an agent session on the board or an adoption
    /// (`ItemRow.cornerMark`): beside the title a mark took room the title is short of, on a
    /// phone most of all. The icon is cut away around the mark's own outline (grown by a gap)
    /// rather than the mark laid on a ground of its own, so it reads on any row's color (a
    /// selected, flagged or faded row); a rectangle around it took a corner of the icon that a
    /// diagonal mark (the link) leaves alone.
    @ViewBuilder private var stateIcon: some View {
        let icon = StateIconView(item: item, size: 15 * scale, isMerging: row.isMerging)
        if let corner = row.cornerMark {
            let mark = CGSize(width: 9.5 * scale, height: 8 * scale)
            let offset = CGSize(width: 3.5 * scale, height: 3 * scale)
            let gap = 1.5 * scale
            icon
                .mask {
                    // The glyph drawn out of the icon at points on two circles: its outline grown
                    // by the gap. Where the mark's box is, as the overlay below places it.
                    Canvas { context, size in
                        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                        context.blendMode = .destinationOut
                        let glyph = context.resolve(Image(systemName: corner.symbol))
                        let fit = min(mark.width / glyph.size.width, mark.height / glyph.size.height)
                        let fitted = CGSize(width: glyph.size.width * fit, height: glyph.size.height * fit)
                        let center = CGPoint(x: size.width + offset.width - mark.width / 2, y: size.height + offset.height - mark.height / 2)
                        let rect = CGRect(x: center.x - fitted.width / 2, y: center.y - fitted.height / 2, width: fitted.width, height: fitted.height)
                        for radius in [gap / 2, gap] {
                            for step in 0 ..< 24 {
                                let angle = Double(step) / 24 * 2 * .pi
                                context.draw(glyph, in: rect.offsetBy(dx: cos(angle) * radius, dy: sin(angle) * radius))
                            }
                        }
                    }
                    .fontWeight(.bold)
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: corner.symbol)
                        .resizable()
                        // Bold, as on the Mac: the link's rings are thin at this size.
                        .fontWeight(.bold)
                        .scaledToFit()
                        .frame(width: mark.width, height: mark.height)
                        .foregroundStyle(.secondaryText)
                        .offset(offset)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(item.stateDescription(isMerging: row.isMerging)), \(corner.label)")
        } else {
            icon
        }
    }

    /// What marks the item beside its title: where a held row goes, a fork PR's upstream side, why
    /// it is in the Inbox, why a Shelf item woke. An agent session or an adoption marks the state
    /// icon instead (`stateIcon`).
    @ViewBuilder private var tags: some View {
        if let heading = row.heading {
            HeadingMarker(heading: heading).fixedSize()
        }
        if let fork = row.fork {
            Chip(text: fork.label, color: fork.isStale ? .orange : .secondaryText)
                .fixedSize()
                .accessibilityHint(fork.help)
        }
        if let note = row.note {
            HStack(spacing: 0) {
                Chip(text: note.reasonLabel, color: .accentColor).fixedSize()
                if let triage = row.triage, density.showsNotes {
                    Reveal(part: \.showsNotes, gap: 5, anchor: .trailing) { Chip(text: triage.rawValue).fixedSize() }
                }
            }
        }
    }

    @ViewBuilder private var wakeTag: some View {
        if let reason = row.wakeReason {
            Chip(text: reason, color: .purple).fixedSize()
        }
    }

    /// The board's Comment.
    @ViewBuilder private var comment: some View {
        if let comment = row.comment {
            Image(systemName: "text.bubble").font(.caption2).foregroundStyle(.tertiaryText)
            Text(comment)
                .font(.caption)
                .foregroundStyle(.secondaryText)
                .lineLimit(1)
                .frame(maxWidth: 220, alignment: .leading)
                .fixedSize()
        }
    }

    /// The latest event, at the right edge of the title's column.
    @ViewBuilder private var summary: some View {
        if let summary = row.insight.summary, let at = row.insight.summaryAt {
            Text("\(summary) \(at.compactAge())")
                .font(.caption)
                .foregroundStyle(eventStyle)
                .lineLimit(1)
                .frame(maxWidth: 190, alignment: .trailing)
                .fixedSize()
        }
    }

    private var author: some View {
        let login = item.author
        let badges = login.map(model.badges(for:)) ?? []
        let unvouched = model.contribution(for: login)?.isUnvouched(badges: badges) ?? false
        return HStack(spacing: 5) {
            AvatarView(login: login, size: columns.avatar)
            Text(login ?? "ghost")
                .font(.footnote)
                .italic(unvouched)
                .lineLimit(1)
            Spacer(minLength: 0)
            BadgeIcons(login: login, size: 13 * scale)
        }
    }

    /// In the Parity tab, the other end of the pair: the upstream PR promoted from a staging PR,
    /// or the staging PR of an upstream one.
    @ViewBuilder private var link: some View {
        if let paired = row.paired {
            HStack(spacing: 4) {
                StateIconView(item: paired, size: 13 * scale, isMerging: row.pairedIsMerging)
                Text("#\(String(paired.number))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondaryText)
                    .lineLimit(1)
            }
        }
    }

    private var review: some View {
        // Always a view, so its column keeps its room without a mark.
        ZStack {
            if let mark = row.insight.reviewMark.symbol {
                Image(systemName: mark.name)
                    .font(.system(size: 11 * scale * row.insight.reviewMark.symbolScale, weight: .bold))
                    .foregroundStyle(mark.tint.color)
            }
        }
    }

    @ViewBuilder private var turn: some View {
        if let mark = row.turnMark {
            Text(mark.text)
                .font(.caption)
                .fontWeight(mark.isMine ? .bold : .regular)
                // The label color itself: `.primary` would follow a dimmed container.
                .foregroundStyle(mark.isMine ? Color.primary : Color.tertiaryText)
                .lineLimit(1)
        }
    }

    /// Solid with the `ready` label, hollow without.
    private var ci: some View {
        // Always a view, so its column keeps its room without a dot.
        ZStack {
            if item.kind == .pullRequest, let tint = item.ciTint {
                let color: Color = tint == .gray ? .gray : tint.color
                if item.isMarkedReady {
                    Circle().fill(color)
                } else {
                    Circle().strokeBorder(color, lineWidth: 1.5)
                }
            }
        }
        .frame(width: 9 * scale, height: 9 * scale)
    }

    /// Deletions right-aligned in a slot as wide as "−888", additions just before them, so the
    /// minus signs of sizes up to three digits line up down the list, as on the Mac. Without tests
    /// once they are counted; in grays touched with red and green until then. A size that changes in
    /// place (its tests just counted, a push) rolls to its new numbers.
    @ViewBuilder private var size: some View {
        if let size = row.size {
            HStack(spacing: 5) {
                Text(verbatim: "+\(size.additions)").foregroundStyle(size.isCounted ? Color.diffAdded : .rawAdded)
                    .contentTransition(.numericText(value: Double(size.additions)))
                AtLeastAsWide {
                    Text(verbatim: "−\(size.deletions)").foregroundStyle(size.isCounted ? Color.diffRemoved : .rawRemoved)
                        .contentTransition(.numericText(value: Double(size.deletions)))
                    Text("−888").hidden()
                }
            }
            .font(.caption.monospacedDigit())
            .lineLimit(1)
            .animation(.snappy, value: SizeKey(size))
        }
    }

    /// What of a size changes its look: its numbers and whether its tests are counted.
    private struct SizeKey: Equatable {
        let additions: Int, deletions: Int, isCounted: Bool
        init(_ size: ItemRow.Size) { (additions, deletions, isCounted) = (size.additions, size.deletions, size.isCounted) }
    }

    /// The row's one time: when the item was last updated, or how long ago it was opened while
    /// the list is sorted by that (the Mac's Age and Upd columns in the room for one). Where a
    /// one-line row has an Age column of its own (`RowDensity.showsAge`), always the update.
    ///
    /// `saysTurn`: in a two-line row it stands for the Turn column too, by its weight alone:
    /// the label color and a little heavier when the move is mine (a review asked of me
    /// included), gray when it is theirs, and fainter once theirs has been quiet for a week.
    private func time(saysTurn: Bool) -> some View {
        let mark = saysTurn ? row.turnMark : nil
        let isMine = mark?.isMine == true
        let showsAge = model.sort.key == .age && (density.usesTwoLines || !density.showsAge)
        let isQuiet = mark != nil && !isMine && !showsAge && Date().timeIntervalSince(item.updatedAt) >= 7 * 86400
        return Text((showsAge ? item.createdAt : item.updatedAt).compactAge())
            .font(.caption.monospacedDigit().weight(isMine ? .medium : .regular))
            // The label color itself: `.primary` would follow a dimmed container.
            .foregroundStyle(isMine ? AnyShapeStyle(Color.primary) : isQuiet ? .tertiaryText : .secondaryText)
            .lineLimit(1)
            .fixedSize()
            .layoutPriority(2)
            .accessibilityValue(mark.map { $0.isMine ? "Your turn" : "Their turn" } ?? "")
    }
}

/// Where a selected row held in its place goes once another is picked ("→ Good"): a capsule in the
/// accent, dashed and faint while the change is on its way to GitHub, solid once it has it.
private struct HeadingMarker: View {
    let heading: ItemRow.Heading

    var body: some View {
        Text(heading.label)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(heading.isSent ? AnyShapeStyle(.white) : AnyShapeStyle(Color.accentColor.opacity(0.8)))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background {
                if heading.isSent {
                    Capsule().fill(Color.accentColor)
                } else {
                    Capsule().strokeBorder(Color.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2]))
                }
            }
            .accessibilityLabel(heading.isSent ? heading.label : "\(heading.label), sending")
    }
}

/// An area before a title, set as the title's own tags are, on a ground in place of the brackets: it
/// is the board's, not the author's. Capitals are nearly as tall as a bracket (which goes from 2.6 pt
/// under the baseline to 11 over it, at 15 pt): the ground is as little taller as keeps them off its edge.
private struct AreaTag: View {
    let text: String
    let scale: CGFloat

    var body: some View {
        Text(verbatim: text)
            .font(.subheadline)
            .foregroundStyle(.secondaryText)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 3.5)
            .background(alignment: .centerFirstTextBaseline) {
                RoundedRectangle(cornerRadius: 3.5 * scale)
                    .fill(Color.secondaryText.opacity(0.15))
                    .frame(height: 15.5 * scale)
                    .alignmentGuide(.firstTextBaseline) { _ in 12.6 * scale }
            }
    }
}

/// A row's title, without the tags that the area's tag before it stands for. While the list moves
/// between widths of which one has the tags in full (or a column for the area, and so the whole
/// title), the tags are apart from the rest, which moves over as they grow.
private struct RowTitle: View {
    @Environment(ListWidth.self) private var listWidth
    let title: String
    /// The area whose tag is before the title.
    let area: Area?
    /// The area whose tag is there in the narrower rows only.
    let movingArea: Area?
    let showsFullTags: Bool

    var body: some View {
        // Read out whole.
        content.accessibilityLabel(title)
    }

    @ViewBuilder private var content: some View {
        let shown = area.map { TitlePrefix.title(title, after: $0) } ?? title
        let movesArea = movingArea != nil && listWidth.changes(\.showsArea)
        if movesArea || listWidth.changes(\.showsFullTags),
           let (tags, rest) = TitlePrefix.tagForms(
               shown, after: movesArea ? movingArea : nil, fullTags: showsFullTags
           )
        {
            HStack(spacing: 0) {
                // Either changes with the same width, so as far along.
                MovingTags(tags: tags, part: movesArea ? \.showsArea : \.showsFullTags)
                Text(itemTitle: rest, shortenedTags: false, codeFont: .footnote.monospaced(), tagStyle: AnyShapeStyle(.primary))
            }
        } else {
            Text(itemTitle: shown, shortenedTags: !showsFullTags, codeFont: .footnote.monospaced(), tagStyle: .secondaryText)
        }
    }
}

/// A title's tags, each going from its short form to its full one or back.
private struct MovingTags: View {
    @Environment(ListWidth.self) private var listWidth
    let tags: [TitlePrefix.TagForms]
    let part: KeyPath<RowDensity, Bool>

    var body: some View {
        let share = listWidth.share(of: part)
        HStack(spacing: 0) {
            ForEach(tags.indices, id: \.self) { index in
                let tag = tags[index]
                if tag.short == tag.full {
                    Text(verbatim: tag.full).fixedSize()
                } else {
                    Morph(share: share) { Text(verbatim: tag.short) } wide: { Text(verbatim: tag.full) }
                }
            }
        }
        .foregroundStyle(.secondaryText)
    }
}

/// A one-line row's title, and after it, only where the whole title leaves room, the board's
/// Comment and, at the trailing edge, the latest event.
///
/// On the way to a width whose rows have neither they are gone early, before most of them are run
/// into, and back from it they come as late.
private struct TitleLine<Title: View, Wake: View, Comment: View, Event: View>: View {
    @Environment(ListWidth.self) private var listWidth
    /// The latest event is what woke the item: the wake's tag is for when it doesn't show.
    let wakeIsEvent: Bool
    @ViewBuilder let title: Title
    @ViewBuilder let wake: Wake
    @ViewBuilder let comment: Comment
    @ViewBuilder let event: Event

    var body: some View {
        let share = listWidth.share(of: \.showsNotes)
        let notes = min(1, max(0, share * 5 - 4))
        TitleLineLayout(wakeIsEvent: wakeIsEvent, notes: notes, wakeForEvent: min(1, max(0, 4 - share * 5))) {
            HStack(spacing: TitleLineLayout.spacing) { title }
            // As wide as they are let be: not at all, where there is no room.
            HStack(spacing: 0) { wake }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped()
            HStack(spacing: 5) { comment }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped().opacity(notes)
            HStack(spacing: 0) { event }.frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing).clipped().opacity(notes)
        }
    }
}

/// `TitleLine`'s four views in the order it has them. `ViewThatFits` over a stack for each case did
/// the same at three times the layout, too slow for a list on the move.
private struct TitleLineLayout: Layout {
    let wakeIsEvent: Bool
    /// How much the Comment and the latest event show: at none they take no room.
    let notes: CGFloat
    /// How much of the wake's tag shows where the latest event would fit in its place.
    let wakeForEvent: CGFloat

    static let spacing: CGFloat = 5
    /// What is between the title (or the Comment) and the trailing edge or the event at the least.
    private var gap: CGFloat { Self.spacing + 8 }

    struct Widths {
        var title, wake, comment, event: CGFloat
        var height: CGFloat
    }

    func makeCache(subviews: Subviews) -> Widths {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return Widths(
            title: sizes[0].width, wake: sizes[1].width, comment: sizes[2].width, event: sizes[3].width,
            height: sizes.map(\.height).max() ?? 0
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Widths) -> CGSize {
        let width = proposal.width ?? cache.title
        return CGSize(width: width.isFinite ? width : cache.title, height: cache.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Widths) {
        func before(_ width: CGFloat) -> CGFloat { width > 0 ? Self.spacing + width : 0 }
        let wakeBesideEvent = wakeIsEvent ? 0 : before(cache.wake)
        let eventRoom = gap + before(cache.event)
        let eventFits = cache.event > 0 && cache.title + wakeBesideEvent + eventRoom <= bounds.width
        let commentFits = cache.comment > 0 && notes > 0
            && cache.title + wakeBesideEvent + before(cache.comment) + eventRoom <= bounds.width

        let wake = wakeIsEvent && eventFits ? cache.wake * wakeForEvent : cache.wake
        let titleRoom = max(0, bounds.width - Self.spacing - before(wake))
        // Cut short, it takes less than the room it has.
        let title = cache.title <= titleRoom
            ? cache.title : subviews[0].sizeThatFits(ProposedViewSize(width: titleRoom, height: nil)).width
        var x = bounds.minX
        func place(_ index: Int, width: CGFloat, at x: CGFloat) {
            subviews[index].place(
                at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
        }
        place(0, width: title, at: x)
        x += title + Self.spacing
        place(1, width: wake, at: x)
        if wake > 0 { x += wake + Self.spacing }
        place(2, width: commentFits ? cache.comment : 0, at: x)
        let event = eventFits && notes > 0 ? cache.event : 0
        place(3, width: event, at: bounds.maxX - event)
    }
}

/// A part of a two-line row's first line that only the narrower end's rows have, while the list is
/// on its way from or to it.
private struct NarrowerOnly<Content: View>: View {
    @Environment(ListWidth.self) private var listWidth
    let part: KeyPath<RowDensity, Bool>
    @ViewBuilder let content: Content

    var body: some View {
        if listWidth.changes(part) {
            Reveal(part: part, isNarrower: true, gap: 5) { content }
        }
    }
}

/// A two-line row's note where the first line has the Comment: the latest event, and on the way
/// from or to a width whose first line has no room for it the Comment too, one giving way to the other.
private struct SecondLineNote: View {
    @Environment(ListWidth.self) private var listWidth
    let comment: String
    let event: String?
    let eventStyle: AnyShapeStyle

    var body: some View {
        let share = listWidth.share(of: \.showsNotes)
        if event != nil || share < 1 {
            ZStack(alignment: .leading) {
                if share < 1 { Text(comment).foregroundStyle(.tertiaryText).opacity(ListWidth.fade(share).narrow) }
                if let event { Text(event).foregroundStyle(eventStyle).opacity(ListWidth.fade(share).wide) }
            }
            .lineLimit(1)
        }
    }
}

/// Its first view at its own width or the second's, whichever is wider, at the trailing end;
/// the second is only a measure (hide it).
private struct AtLeastAsWide: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let own = view.sizeThatFits(.unspecified)
        let floor = subviews.dropFirst().first?.sizeThatFits(.unspecified).width ?? 0
        return CGSize(width: max(own.width, floor), height: own.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            view.place(at: CGPoint(x: bounds.maxX - size.width, y: bounds.minY), proposal: ProposedViewSize(size))
        }
    }
}

private extension View {
    /// A column of a row: its width whether or not the row has anything to put in it. A frame
    /// on a cell that is empty for this row (an issue has no size, no checks, no review) lays
    /// out nothing, and the columns after it would move over.
    func column(_ width: CGFloat, alignment: Alignment = .center) -> some View {
        ZStack { self }.frame(width: width, alignment: alignment)
    }
}
