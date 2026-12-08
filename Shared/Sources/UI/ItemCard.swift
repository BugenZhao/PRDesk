import SwiftUI

/// An item told in one card, read without opening it: above the menu of a held row (iOS,
/// `ItemPreview`), and for a link to the item in a page (`LinkPreviewCard`). The whole title; the
/// beginning of the description, where it is at hand; the author as a name's menu tells of them
/// in a page (PRs merged, each affiliation and why, the profile's company and bio); then where the
/// item stands: the board's Status, Priority, Area and Comment, reviews, CI and size, the latest event
/// and whose turn it is, the labels, and when it was opened and last updated. Nothing here costs
/// a request.
struct ItemCard: View {
    @Environment(AppModel.self) private var model
    let row: ItemRow
    /// The beginning of the description (`ItemExcerpt`).
    var excerpt: String?

    private var item: Item { row.item }

    #if os(macOS)
        private static let padding: CGFloat = 14
        private static let noteFont = Font.subheadline
        private static let factFont = Font.callout
    #else
        private static let padding: CGFloat = 16
        private static let noteFont = Font.caption
        private static let factFont = Font.footnote
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                stateLine
                title
            }
            if let excerpt {
                Text(excerpt)
                    .font(Self.factFont)
                    .foregroundStyle(.secondaryText)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            author
            facts
            if !item.labels.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(item.labels, id: \.name) { LabelChip(name: $0.name, hex: $0.color) }
                }
            }
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The state, the number (and the repository when it isn't vLLM's), the pin, the dates.
    private var stateLine: some View {
        HStack(spacing: 6) {
            StateIconView(item: item, size: 15, isMerging: row.isMerging)
            ItemStateChip(item: item)
            Text(item.isUpstream ? "#\(String(item.number))" : "\(item.repo)#\(String(item.number))")
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.head)
            if row.isPinned {
                Image(systemName: "pin.fill").font(.caption2)
            }
            Spacer(minLength: 8)
            Text("opened \(item.createdAt.compactAge()) · updated \(item.updatedAt.compactAge())")
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
        .font(Self.noteFont)
        .foregroundStyle(.secondaryText)
    }

    /// In full, tags too: the row cuts it at its end and shortens its tags.
    private var title: some View {
        Text(itemTitle: item.title, shortenedTags: false, codeFont: .callout.monospaced().weight(.semibold), tagStyle: .secondaryText)
            .font(.headline)
            .lineLimit(8)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Author

    private var author: some View {
        let login = item.author
        let badges = login.map(model.badges(for:)) ?? []
        let contribution = model.contribution(for: login)
        let unvouched = contribution?.isUnvouched(badges: badges) ?? false
        let lines = personFacts(contribution: contribution, badges: badges) + profileLines(login, badges: badges)
        return HStack(alignment: .top, spacing: 10) {
            AvatarView(login: login, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(login ?? "ghost")
                        .font(.subheadline.weight(.semibold))
                        .italic(unvouched)
                        .lineLimit(1)
                    BadgeIcons(login: login, size: 14)
                }
                ForEach(lines, id: \.self) { line in
                    Text(line).lineLimit(2)
                }
                .font(Self.noteFont)
                .foregroundStyle(.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    /// The profile's company and bio, which the badges are partly worked out from; a company
    /// a badge already names ("@IBM" beside IBM's) is left out.
    private func profileLines(_ login: String?, badges: [Badge]) -> [String] {
        guard let login, let user = model.affiliations.users[login.lowercased()] else { return [] }
        let company = user.company.map { $0.trimmingCharacters(in: .whitespaces.union(["@"])) }
        let named = company.map { company in badges.contains { $0.name.caseInsensitiveCompare(company) == .orderedSame } } ?? false
        return [named ? nil : company, user.bio]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { $0.replacing(/\s+/, with: " ") }
    }

    // MARK: Facts

    /// One line for each thing known, a symbol before it.
    @ViewBuilder private var facts: some View {
        let lines = factLines
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: line.symbol)
                            .foregroundStyle(line.tint)
                            .frame(width: 16)
                        line.text
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(Self.factFont)
            .foregroundStyle(.secondaryText)
        }
    }

    private struct FactLine: Identifiable {
        let id: String
        let symbol: String
        var tint: Color = .secondaryText
        let text: Text
    }

    private var factLines: [FactLine] {
        var lines: [FactLine] = []
        // An item that isn't on the desk (a link's) isn't waiting in Triage either.
        if model.isOnBoard(item), row.listedTriage != nil || model.isListed(item) {
            let status = row.listedTriage
            var parts = [status?.rawValue ?? "Triage"]
            if let priority = row.priority { parts.append("\(Self.name(priority)) priority") }
            if let area = row.area { parts.append(area.name) }
            lines.append(FactLine(id: "board", symbol: status?.symbol ?? "tray", text: Text(parts.joined(separator: " · "))))
        }
        if let comment = row.comment, !comment.isEmpty {
            lines.append(FactLine(id: "comment", symbol: "text.bubble", text: Text(comment)))
        }
        if let summary = row.insight.summary {
            let at = row.insight.summaryAt.map { " \($0.compactAge()) ago" } ?? ""
            let turn = row.turnMark.map { $0.isMine ? " · your turn" : " · their turn" } ?? ""
            lines.append(FactLine(
                id: "event", symbol: "clock",
                text: Text("\(summary)\(at)\(Text(turn).fontWeight(row.turnMark?.isMine == true ? .semibold : .regular))")
            ))
        }
        if item.kind == .pullRequest {
            lines += reviewLines
            if let pr = pullRequestLine { lines.append(pr) }
        }
        if !item.assignees.isEmpty {
            lines.append(FactLine(id: "assignees", symbol: "person.2", text: Text("Assigned to \(item.assignees.formatted(.list(type: .and)))")))
        }
        return lines
    }

    /// Who approved, who asked for changes, and of whom a review is asked.
    private var reviewLines: [FactLine] {
        var latest: [String: Item.Review] = [:]
        for review in item.reviews where review.state == "APPROVED" || review.state == "CHANGES_REQUESTED" {
            let key = review.login.lowercased()
            if let seen = latest[key], (seen.submittedAt ?? .distantPast) > (review.submittedAt ?? .distantPast) { continue }
            latest[key] = review
        }
        let reviews = latest.values.sorted { ($0.submittedAt ?? .distantPast) < ($1.submittedAt ?? .distantPast) }
        let approved = reviews.filter { $0.state == "APPROVED" }.map(\.login)
        let changes = reviews.filter { $0.state == "CHANGES_REQUESTED" }.map(\.login)
        var lines: [FactLine] = []
        if !approved.isEmpty {
            lines.append(FactLine(id: "approved", symbol: "checkmark", tint: .green, text: Text("Approved by \(approved.formatted(.list(type: .and)))")))
        }
        if !changes.isEmpty {
            lines.append(FactLine(id: "changes", symbol: "xmark", tint: .red, text: Text("Changes asked by \(changes.formatted(.list(type: .and)))")))
        }
        for line in row.colleagueReviewLines {
            lines.append(FactLine(
                id: line.approves ? "colleagueApproved" : "colleagueChanges",
                symbol: line.approves ? "hand.thumbsup" : "hand.thumbsdown",
                text: Text(line.text)
            ))
        }
        if item.isOpen, !item.reviewRequests.isEmpty {
            lines.append(FactLine(id: "requested", symbol: "eye", text: Text("Review asked of \(item.reviewRequests.formatted(.list(type: .and)))")))
        }
        return lines
    }

    /// CI, mergeability and size on one line.
    private var pullRequestLine: FactLine? {
        var parts: [Text] = []
        if let ci = item.ci {
            parts.append(Text(ciText(ci)).foregroundStyle(ci.failed > 0 ? AnyShapeStyle(.red) : .secondaryText))
        }
        if item.isOpen, item.mergeable == "CONFLICTING" {
            parts.append(Text("conflicts").foregroundStyle(.orange))
        }
        // As the list's size, with all of it after where tests were taken off (the Mac's list has
        // that in its tooltip; a held row's card is where a touch finds it).
        if let size = row.size {
            let lines = Text("\(Text(verbatim: "+\(size.additions)").foregroundStyle(size.isCounted ? Color.diffAdded : .rawAdded)) \(Text(verbatim: "−\(size.deletions)").foregroundStyle(size.isCounted ? Color.diffRemoved : .rawRemoved))")
            if let total = size.total {
                parts.append(Text("\(lines) \(Text(verbatim: "(+\(total.additions) −\(total.deletions) with tests)").foregroundStyle(.secondaryText))"))
            } else {
                parts.append(lines)
            }
        }
        guard let first = parts.first else { return nil }
        let text = parts.dropFirst().reduce(first) { Text("\($0) · \($1)") }
        let tint: Color = switch item.ciTint {
        case .some(let tint): tint == .gray ? .gray : tint.color
        case nil: .secondaryText
        }
        return FactLine(id: "pr", symbol: item.isMarkedReady ? "circle.fill" : "circle", tint: tint, text: text.monospacedDigit())
    }

    /// As the detail's CI summary (`CISummary`).
    private func ciText(_ ci: Item.CIStatus) -> String {
        if ci.failed > 0 { return "CI \(ci.failed) failed" }
        if ci.pending > 0 { return "CI \(ci.pending) pending" }
        switch ci.state {
        case "SUCCESS": return "CI passed"
        case "FAILURE", "ERROR": return "CI cancelled"
        default: return "CI \(ci.state.lowercased())"
        }
    }

    private static func name(_ priority: Priority) -> String {
        switch priority {
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        }
    }
}

/// The card at the width its content takes unwrapped, within `minWidth...maxWidth`, and as tall
/// as that width needs. Offered a frame of another size (the system's, see `PreviewFrame`), it
/// takes the frame and lays the card out at its own size from the top leading corner.
struct CardLayout: Layout {
    let minWidth: CGFloat
    let maxWidth: CGFloat

    private func cardSize(_ view: LayoutSubview) -> CGSize {
        let natural = view.sizeThatFits(.unspecified).width
        let width = min(max(natural, minWidth), maxWidth)
        return CGSize(width: width, height: view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let own = subviews.first.map(cardSize) ?? .zero
        return CGSize(width: proposal.width ?? own.width, height: proposal.height ?? own.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        guard let view = subviews.first else { return }
        view.place(at: bounds.origin, proposal: ProposedViewSize(cardSize(view)))
    }
}
