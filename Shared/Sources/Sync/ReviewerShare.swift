import Foundation

/// The Request Review list (`AppModel.reviewers`), one for every device: a file beside the
/// badges' in the same private repository (`BadgeShare.place`). Unlike the badges, any device
/// changes it: a change is applied to the file as it is on GitHub (an add or a removal, not the
/// whole list, so two devices' changes both stay), and each device reads it back after its syncs.
/// Without a repository the list stays on the device.
actor ReviewerShare {
    /// The file's contents, encoded the same way every time.
    struct List: Codable, Equatable, Sendable {
        var version = 1
        var reviewers: [String]

        func encoded() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            return try encoder.encode(self)
        }
    }

    enum Change: Sendable {
        case add(String)
        case remove(String)

        func applied(to list: [String]) -> [String] {
            switch self {
            case let .add(login):
                list.contains { $0.caseInsensitiveCompare(login) == .orderedSame } ? list : list + [login]
            case let .remove(login):
                list.filter { $0.caseInsensitiveCompare(login) != .orderedSame }
            }
        }
    }

    static let fileName = "reviewers.json"

    /// A device looks for another device's change at most this often on its own.
    private static let readInterval: TimeInterval = 10 * 60
    /// The file this device last took its list from, as "place sha". Until there is one, its
    /// first read joins the two lists (each device kept its own before they were shared).
    private static let importedKey = "reviewersImported"

    private let client: GitHubClient
    private let db: AppDatabase
    private var lastReadAt: Date?

    init(client: GitHubClient, db: AppDatabase) {
        self.client = client
        self.db = db
    }

    /// The list as the file has it, where it is another than the one last read; nil when there is
    /// no repository, it is too soon to look, or nothing changed. `local` is this device's list,
    /// joined to the file's at the first read (and written there, if that adds to it).
    func read(local: [String], force: Bool) async throws -> [String]? {
        guard let place = BadgeShare.place else { return nil }
        if !force, let lastReadAt, Date().timeIntervalSince(lastReadAt) < Self.readInterval { return nil }
        lastReadAt = Date()
        // A mark of another repository is none.
        let imported = try await db.meta(Self.importedKey).flatMap { $0.hasPrefix("\(place) ") ? $0 : nil }
        let remote = try await fetch(place)
        if let remote, imported == "\(place) \(remote.sha)" { return nil }
        if let remote, imported != nil {
            try await db.setMeta(Self.importedKey, "\(place) \(remote.sha)")
            return remote.list
        }
        // The first time with this repository, or its file gone: this device's people join the file.
        let joined = local.reduce(remote?.list ?? []) { Change.add($1).applied(to: $0) }
        if joined != remote?.list {
            try await write(joined, over: remote?.sha, at: place)
        } else if let remote {
            try await db.setMeta(Self.importedKey, "\(place) \(remote.sha)")
        }
        return joined
    }

    /// Applies a change made here to the file; the list it then holds (with other devices'
    /// changes), or nil when there is no repository.
    func send(_ change: Change) async throws -> [String]? {
        guard let place = BadgeShare.place else { return nil }
        // Another device may write between the read and the write: GitHub refuses a write over a
        // file that isn't the one read, and the change is made again on the new one.
        for attempt in 1 ... 3 {
            let remote = try await fetch(place)
            let list = change.applied(to: remote?.list ?? [])
            if list == remote?.list {
                if let remote { try await db.setMeta(Self.importedKey, "\(place) \(remote.sha)") }
                return list
            }
            do {
                try await write(list, over: remote?.sha, at: place)
                return list
            } catch let GraphQLClientError.http(status, _) where (status == 409 || status == 422) && attempt < 3 {
                continue
            }
        }
        return nil
    }

    // MARK: The file

    private struct Remote {
        var list: [String]
        var sha: String
    }

    private func fetch(_ place: BadgeShare.Place) async throws -> Remote? {
        let data: Data
        switch place {
        case let .file(url):
            let file = Self.localFile(url)
            guard let contents = try? Data(contentsOf: file) else { return nil }
            data = contents
        case let .repository(owner, name):
            guard let entry = try await entries(owner: owner, name: name).first(where: { $0.name == Self.fileName })
            else { return nil }
            let blob: Blob = try await client.rest("GET", "/repos/\(owner)/\(name)/git/blobs/\(entry.sha)")
            guard let content = Data(base64Encoded: blob.content, options: .ignoreUnknownCharacters) else {
                throw BadgeShare.Failure.unreadable
            }
            data = content
        }
        return try Remote(list: JSONDecoder().decode(List.self, from: data).reviewers, sha: BadgeShare.blobSHA(data))
    }

    private func write(_ list: [String], over sha: String?, at place: BadgeShare.Place) async throws {
        let data = try List(reviewers: list).encoded()
        switch place {
        case let .file(url):
            try data.write(to: Self.localFile(url), options: .atomic)
        case let .repository(owner, name):
            if isDryRun("write \(list) to \(place)/\(BadgeShare.directory)/\(Self.fileName)") { return }
            let repository: Repository = try await client.rest("GET", "/repos/\(owner)/\(name)")
            guard repository.private else { throw BadgeShare.Failure.notPrivate("\(owner)/\(name)") }
            try await client.rest(
                "PUT", "/repos/\(owner)/\(name)/contents/\(BadgeShare.directory)/\(Self.fileName)",
                json: Put(message: "Update reviewers", content: data.base64EncodedString(), sha: sha)
            )
        }
        try await db.setMeta(Self.importedKey, "\(place) \(BadgeShare.blobSHA(data))")
    }

    /// A test's file is beside its badges file.
    private static func localFile(_ badges: URL) -> URL {
        badges.deletingLastPathComponent().appendingPathComponent(fileName)
    }

    private struct Repository: Decodable {
        var `private`: Bool
    }

    private struct Entry: Decodable {
        var name: String
        var sha: String
    }

    private struct Blob: Decodable {
        var content: String
    }

    private struct Put: Encodable {
        var message: String
        var content: String
        var sha: String?
    }

    private func entries(owner: String, name: String) async throws -> [Entry] {
        do {
            return try await client.rest("GET", "/repos/\(owner)/\(name)/contents/\(BadgeShare.directory)")
        } catch GraphQLClientError.http(status: 404, _) {
            return []
        }
    }
}
