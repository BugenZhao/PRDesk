import Foundation

/// The viewer's own PRs on their fork (SPEC §3.4): work opened there for now, the parity agent's
/// staging PRs apart (`Parity`). They are listed in the dashboard's Fork section, joined to
/// upstream PRs by branch: a fork PR may be based on the branch of an upstream PR the viewer opened
/// from the fork, and a branch may move upstream as a PR of its own (its twin).
enum Fork {
    /// The same fork as the parity agent's.
    static var repo: String { Parity.repo }
    /// Its owner, whose upstream PRs come from its branches.
    static var owner: String { String(repo.prefix { $0 != "/" }) }

    /// The fork search for the viewer's own PRs; the agent's are `Parity.qualifier`.
    static func qualifier(viewer: String) -> String { "is:pr author:\(viewer)" }

    /// An upstream PR the fork's owner opened: its head branch is the fork's.
    static func isFromFork(_ item: Item) -> Bool {
        item.isUpstream && item.kind == .pullRequest && sameLogin(item.author, owner)
    }

    /// Whether `head` holds `branch` of `repo`: its head branch in the same repository, or, for the
    /// fork's branches, an upstream PR opened from it.
    static func holds(_ head: Item, branch: String, in repo: String) -> Bool {
        guard head.kind == .pullRequest, head.headRef == branch else { return false }
        if head.repo.caseInsensitiveCompare(repo) == .orderedSame { return true }
        return repo.caseInsensitiveCompare(self.repo) == .orderedSame && isFromFork(head)
    }

    /// The keys a PR's head branch goes by in stacks (`Stacks`): its own repository's, and for an
    /// upstream PR from the fork the fork's too, where fork PRs are based on it.
    static func headKeys(_ item: Item) -> [String] {
        guard let head = item.headRef else { return [] }
        let own = "\(item.repo.lowercased()):\(head)"
        return isFromFork(item) ? [own, "\(repo.lowercased()):\(head)"] : [own]
    }

    /// What a fork PR's row says about its upstream side.
    struct Note: Hashable, Sendable {
        enum Kind: Hashable, Sendable {
            /// Its branch has an open PR upstream.
            case upstream
            /// Its branch's upstream PR merged or closed: the fork PR is left over.
            case upstreamGone
            /// The PR whose branch it is based on merged or closed.
            case baseGone
        }

        var kind: Kind
        var other: Item

        /// Left over: the work went on elsewhere. Sorted last in its section.
        var isStale: Bool { kind != .upstream }

        /// The tag's text: "upstream #68841", "upstream #68841 merged", "base #70361 closed".
        var label: String {
            let number = "#\(String(other.number))"
            let gone = other.state == .merged ? "merged" : "closed"
            return switch kind {
            case .upstream: "upstream \(number)"
            case .upstreamGone: "upstream \(number) \(gone)"
            case .baseGone: "base \(number) \(gone)"
            }
        }

        /// The tag's tooltip.
        var help: String {
            let name = "\(other.repo)#\(other.number)"
            return switch kind {
            case .upstream: "Its branch is open upstream as \(name)"
            case .upstreamGone: "Its branch went upstream as \(name), \(other.state == .merged ? "merged" : "closed"): close this one?"
            case .baseGone: "Based on the branch of \(name), \(other.state == .merged ? "merged" : "closed"): close or rebase this one?"
            }
        }
    }

    /// The fork PRs' links to upstream, worked out from the stored items.
    struct Links: Sendable {
        /// By fork PR: the upstream PR on its branch.
        var upstreamOf: [Item.ID: Item] = [:]
        /// By upstream PR: the fork PR on its branch.
        var forkOf: [Item.ID: Item] = [:]
        /// By fork PR: what its row says.
        var notes: [Item.ID: Note] = [:]
    }

    /// Links for the viewer's fork PRs among `items`. A branch with several upstream PRs takes the
    /// open one, else the newest; a fork PR's base, the open PR holding its base branch, else the
    /// newest.
    static func links(in items: [Item], viewer: String?) -> Links {
        let mine = items.filter { $0.isOnFork && sameLogin($0.author, viewer) }
        guard !mine.isEmpty else { return Links() }
        let prs = items.filter { $0.kind == .pullRequest }
        let fromFork = prs.filter(isFromFork)
        func best(_ candidates: [Item]) -> Item? {
            candidates.max { ($0.isOpen ? 1 : 0, $0.createdAt) < ($1.isOpen ? 1 : 0, $1.createdAt) }
        }
        var links = Links()
        for item in mine {
            if let head = item.headRef, let upstream = best(fromFork.filter { $0.headRef == head }) {
                links.upstreamOf[item.id] = upstream
                if links.forkOf[upstream.id].map({ !$0.isOpen && item.isOpen }) ?? true { links.forkOf[upstream.id] = item }
                links.notes[item.id] = Note(kind: upstream.isOpen ? .upstream : .upstreamGone, other: upstream)
            }
            // Only an open fork PR can be left over; a stale twin says more than a stale base.
            guard item.isOpen, links.notes[item.id]?.isStale != true,
                  let base = item.baseRef, base != Stacks.defaultBranch,
                  let holder = best(prs.filter { $0.id != item.id && holds($0, branch: base, in: item.repo) }),
                  !holder.isOpen
            else { continue }
            links.notes[item.id] = Note(kind: .baseGone, other: holder)
        }
        return links
    }
}
