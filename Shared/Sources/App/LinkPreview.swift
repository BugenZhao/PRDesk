import Foundation
import Observation

/// What is shown of the item a link points to, before opening it: what the app has of it at once,
/// and what is fetched of an item it doesn't have. Looking is not opening: nothing is stored or
/// marked as viewed or read.
@MainActor
@Observable
final class LinkPreview {
    /// `owner/name`, lowercased.
    let repo: String
    let number: Int
    private(set) var item: Item?
    private(set) var excerpt: String?
    private(set) var failure: String?
    @ObservationIgnored let model: AppModel

    init(repo: String, number: Int, model: AppModel) {
        self.repo = repo.lowercased()
        self.number = number
        self.model = model
        item = model.knownItem(repo: repo, number: number)
        if item == nil, let fetched = model.linkPreviews.cached(key) { show(fetched) }
    }

    /// The item's `Item.repoNumber`.
    var key: String { "\(repo)#\(number)" }

    /// Nothing of the item is at hand: `load` asks GitHub.
    var needsFetch: Bool { item == nil }

    /// Fetches the item, or of an item the app has the description, from the stored detail only.
    func load() async {
        if let item {
            if excerpt == nil, let detail = try? await model.db.cachedDetail(itemID: item.id) {
                excerpt = ItemExcerpt.make(from: detail.bodyText)
            }
            return
        }
        do {
            try await show(model.linkPreviews.fetch(repo: repo, number: number, with: model.engine))
        } catch {
            failure = error.localizedDescription
        }
    }

    /// The item could be on the desk and isn't.
    var canAddToDesk: Bool { item.map(model.canAddToDesk) ?? false }

    func addToDesk() {
        if let item { model.addToDesk(previewed: item) }
    }

    private func show(_ fetched: LinkPreviews.Fetched) {
        excerpt = fetched.excerpt
        item = fetched.item
    }
}

/// Items fetched for previews, kept for this run only. The budget is shared with everything else:
/// one request at a time for an item, a closed one's kept for good, an open one's for a while,
/// and a failed one not repeated at once.
@MainActor
final class LinkPreviews {
    struct Fetched {
        var item: Item
        var excerpt: String?
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static let openLifetime: TimeInterval = 10 * 60
    private static let failureLifetime: TimeInterval = 60

    private var fetched: [String: Fetched] = [:]
    private var failures: [String: (at: Date, failure: Failure)] = [:]
    private var requests: [String: Task<Fetched, any Error>] = [:]

    func cached(_ key: String) -> Fetched? {
        guard let entry = fetched[key] else { return nil }
        return !entry.item.isOpen || -entry.item.fetchedAt.timeIntervalSinceNow < Self.openLifetime ? entry : nil
    }

    /// Runs to its end even if nobody looks any more: it is paid for, and kept.
    func fetch(repo: String, number: Int, with engine: SyncEngine) async throws -> Fetched {
        let key = "\(repo)#\(number)"
        if let entry = cached(key) { return entry }
        if let (at, failure) = failures[key], -at.timeIntervalSinceNow < Self.failureLifetime { throw failure }
        let request = requests[key] ?? Task {
            let (item, body) = try await engine.fetchPreview(repo: repo, number: number)
            return Fetched(item: item, excerpt: ItemExcerpt.make(from: body))
        }
        requests[key] = request
        defer { requests[key] = nil }
        do {
            let entry = try await request.value
            fetched[key] = entry
            failures[key] = nil
            return entry
        } catch {
            failures[key] = (Date(), Failure(message: error.localizedDescription))
            throw error
        }
    }
}
