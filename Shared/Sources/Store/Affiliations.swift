import Foundation
import GRDB

/// Public profile facts about a GitHub user, used to infer affiliations.
struct UserInfo: Codable, Hashable, Sendable {
    /// Lowercased login.
    var login: String
    var company: String?
    /// Public organization memberships.
    var orgs: [String]
    /// Domains of the user's commit emails in the repository.
    var emailDomains: [String]
    /// Domain of the public email on the profile; empty when there is none, nil until fetched.
    var profileEmailDomain: String?
    /// The profile bio; empty when there is none, nil until fetched.
    var bio: String?
    var fetchedAt: Date
    /// PRs merged in the repository, refreshed on its own schedule.
    var mergedCount: Int?
    var mergedFetchedAt: Date?
}

extension UserInfo: FetchableRecord, PersistableRecord {
    static let databaseTableName = "userInfo"
}

extension UserInfo {
    /// The first handle mentioned in the bio other than vllm-project, e.g. `mistralai` in
    /// "Software Engineer @mistralai": the employer, when there is one. Later mentions tend to be
    /// projects contributed to or past jobs ("Contributor to @vllm-project, @llm-d", "prev @Huawei").
    var bioHandle: String? {
        guard let bio, !bio.isEmpty else { return nil }
        return bio.matches(of: /@([A-Za-z0-9][A-Za-z0-9-]*)/).lazy.map { String($0.output.1) }
            .first { !sameLogin($0, "vllm-project") }
    }
}

extension UserInfo {
    /// The company field without the past employers in it: "MOSI" in "MOSI, prev @Huawei", nil in
    /// "ex @Alibaba". A past employer ends at the next separator.
    var currentCompany: String? {
        guard let company else { return nil }
        let current = company.replacing(/(^|[^\w@-])(?:ex|former|formerly|prev|previous|previously)\b[^,|;\/·•()\n]*/.ignoresCase()) { $0.output.1 }
        return current.contains { $0.isLetter || $0.isNumber } ? current : nil
    }

    /// What follows "at" or "@ " in the bio ("currently works at Huawei", "inference systems @
    /// meta"), up to the first word of a past job: from there on, even on the next line, it may all
    /// be the past. A handle (`@mistralai`) isn't one: `bioHandle` reads those.
    var bioWorkplaces: [String] {
        guard let bio, !bio.isEmpty else { return [] }
        let past = bio.firstRange(of: /\b(?:ex|former|formerly|prev|previous|previously|interned)\b/.ignoresCase())
        return bio[..<(past?.lowerBound ?? bio.endIndex)]
            .matches(of: /(?:@[ \t]+|\bat[ \t]+)([\p{L}\p{N}][^@|,;·•()\n\r]*)/.ignoresCase())
            .map { $0.output.1.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".!"))) }
    }

    /// The first of `bioWorkplaces` that names `org`, unless the company field names another
    /// employer.
    func bioWorkplace(naming org: Org) -> String? {
        ProfileText(self).bioWorkplace(naming: org)
    }
}

/// What a profile's free text says about where someone works, read once for all the orgs: reading
/// it takes milliseconds.
private struct ProfileText {
    let company: String?
    /// The employers the company field names.
    let employers: Set<Org>
    let bioHandle: String?
    let bioWorkplaces: [String]

    init(_ user: UserInfo) {
        let company = user.currentCompany
        self.company = company
        employers = company.map { company in Set(Org.allCases.filter { !$0.isProject && $0.matches(company: company) }) } ?? []
        bioHandle = user.bioHandle
        bioWorkplaces = user.bioWorkplaces
    }

    func bioWorkplace(naming org: Org) -> String? {
        guard !namesOtherEmployer(than: org) else { return nil }
        return bioWorkplaces.first(where: org.matches(workplace:))
    }

    /// Whether the company field names an employer other than `org`.
    func namesOtherEmployer(than org: Org) -> Bool {
        employers.contains { $0 != org }
    }
}

/// A manual affiliation: `include` adds the badge, otherwise it is suppressed.
struct OrgOverride: Codable, Hashable, Sendable, Identifiable {
    /// Lowercased login.
    var login: String
    var org: Org
    var include: Bool

    var id: String { "\(login)/\(org.rawValue)" }
}

extension OrgOverride: FetchableRecord, PersistableRecord {
    static let databaseTableName = "orgOverride"
}

/// An author's merged PR count in the repository, read against the threshold from Settings.
struct Contribution: Hashable, Sendable {
    var merged: Int
    var threshold: Int

    /// Has landed enough to count as a regular contributor.
    var isRegular: Bool { merged >= threshold }
    /// Nothing merged yet.
    var isFirstTime: Bool { merged == 0 }

    /// A first-timer nothing else vouches for, shown as a caution beside their name: a known
    /// affiliation (`badges`) outweighs an empty record.
    func isUnvouched(badges: [Badge]) -> Bool {
        isFirstTime && badges.isEmpty
    }

    var summary: String {
        isFirstTime ? "No PRs merged in vllm yet" : "\(merged) PR\(merged == 1 ? "" : "s") merged in vllm"
    }
}

/// What hovering a login says about the person: PRs merged, then each affiliation and its source.
func personFacts(contribution: Contribution?, badges: [Badge]) -> [String] {
    (contribution.map { [$0.summary] } ?? []) + badges.map { "\($0.name) — \($0.source)" }
}

struct Badge: Hashable, Sendable {
    var org: Org
    /// Why the badge applies, shown as a tooltip.
    var source: String
    /// Set for a lesser tie to the org, drawn in gray: a vLLM org member or collaborator who isn't
    /// a committer.
    var secondaryName: String?
    /// A name for a full badge other than the org's, e.g. a vLLM code owner who isn't a committer.
    var fullName: String?

    var isSecondary: Bool { secondaryName != nil }
    var name: String { secondaryName ?? fullName ?? org.displayName }

    /// Names accepted by the `org:` filter token: `org:vllm` matches both vLLM tiers,
    /// `org:committer` and `org:member` one each.
    var filterNames: [String] { isSecondary ? [org.rawValue, "member"] : org.filterNames }
}

/// Everything known about affiliations, and the rules that turn it into badges.
struct Affiliations: Equatable, Sendable {
    /// Lowercased login → area, from committers.md.
    var committers: [String: String] = [:]
    /// Lowercased login → paths they own, from CODEOWNERS.
    var codeOwners: [String: [String]] = [:]
    /// Lowercased members of each org's GitHub organizations, as visible to the viewer.
    var members: [Org: Set<String>] = [:]
    /// Lowercased login → role (triage and up), for collaborators on the repository.
    var collaborators: [String: String] = [:]
    /// Lowercased login → their roles in llm-d, e.g. "llm-d Project Leadership", "approver of
    /// llm-d, llm-d-kv-cache".
    var llmdMaintainers: [String: [String]] = [:]
    var users: [String: UserInfo] = [:]
    var overrides: [OrgOverride] = []

    static let committersKey = "committers"
    static let codeOwnersKey = "codeOwners"
    static let membersKey = "orgMembers"
    static let collaboratorsKey = "collaborators"
    static let llmdMaintainersKey = "llmdMaintainers"

    /// Sources in priority order: manual, committers.md (and CODEOWNERS for vLLM), org membership,
    /// profile company, bio, email domains, username. Views ask `AppModel.badges(for:)`, which
    /// keeps the answers.
    func badges(for login: String) -> [Badge] {
        let text = profileText(of: login)
        return Org.allCases.compactMap { badge(org: $0, for: login, text: text) }
    }

    func badge(org: Org, for login: String) -> Badge? {
        badge(org: org, for: login, text: profileText(of: login))
    }

    private func badge(org: Org, for login: String, text: ProfileText?) -> Badge? {
        if let override = override(org: org, for: login) {
            return override.include ? Badge(org: org, source: "added manually") : nil
        }
        return detectedBadge(org: org, for: login, text: text)
    }

    private func profileText(of login: String) -> ProfileText? {
        users[login.lowercased()].map(ProfileText.init)
    }

    /// The manual entry for `login` and `org`, if any.
    func override(org: Org, for login: String) -> OrgOverride? {
        let key = login.lowercased()
        return overrides.first { $0.login == key && $0.org == org }
    }

    /// The badge the public data gives, manual entries aside.
    private func detectedBadge(org: Org, for login: String, text: ProfileText?) -> Badge? {
        let key = login.lowercased()
        if org == .vllm { return vllmBadge(for: key) }
        if org == .llmd, let roles = llmdMaintainers[key], !roles.isEmpty {
            return Badge(org: .llmd, source: roles.joined(separator: "; "))
        }
        return source(of: org, for: key, text: text).map { Badge(org: org, source: $0) }
    }

    /// Whether `login` has the org's full badge (for vLLM, not just the gray member tier), which
    /// is what the affiliation menus check and toggle.
    func hasFullBadge(org: Org, for login: String) -> Bool {
        badge(org: org, for: login).map { !$0.isSecondary } ?? false
    }

    /// The manual entries that toggle the org's full badge for `logins`: when all of them have it,
    /// they lose it (a manual addition is dropped, a detected badge hidden); otherwise those
    /// without it get it (a hidden detected badge is shown again, anything else added manually).
    func toggling(_ org: Org, for logins: [String]) -> (save: [OrgOverride], delete: [OrgOverride]) {
        let keys = Array(Set(logins.map { $0.lowercased() })).sorted()
        var save: [OrgOverride] = []
        var delete: [OrgOverride] = []
        if keys.allSatisfy({ hasFullBadge(org: org, for: $0) }) {
            for key in keys {
                if let manual = override(org: org, for: key), manual.include {
                    delete.append(manual)
                } else {
                    save.append(OrgOverride(login: key, org: org, include: false))
                }
            }
        } else {
            for key in keys where !hasFullBadge(org: org, for: key) {
                if let hidden = override(org: org, for: key), detectedBadge(org: org, for: key, text: profileText(of: key))?.isSecondary == false {
                    delete.append(hidden)
                } else {
                    save.append(OrgOverride(login: key, org: org, include: true))
                }
            }
        }
        return (save, delete)
    }

    private static let codeOwnerPathsShown = 3

    /// Committers and code owners get the full badge; other org members and collaborators a gray one.
    private func vllmBadge(for key: String) -> Badge? {
        if let area = committers[key] {
            return Badge(org: .vllm, source: "committers.md: \(area)")
        }
        if let paths = codeOwners[key], !paths.isEmpty {
            let shown = paths.prefix(Self.codeOwnerPathsShown).joined(separator: ", ")
            let more = paths.count > Self.codeOwnerPathsShown ? " (+\(paths.count - Self.codeOwnerPathsShown))" : ""
            return Badge(org: .vllm, source: "CODEOWNERS: \(shown)\(more)", fullName: "vLLM code owner")
        }
        if members[.vllm]?.contains(key) == true || users[key]?.orgs.contains(where: { sameLogin($0, "vllm-project") }) == true {
            return Badge(org: .vllm, source: "member of vllm-project", secondaryName: "vLLM member")
        }
        if let role = collaborators[key] {
            return Badge(org: .vllm, source: "\(role) access to \(SyncEngine.repo)", secondaryName: "vLLM collaborator")
        }
        return nil
    }

    private func source(of org: Org, for key: String, text: ProfileText?) -> String? {
        if members[org]?.contains(key) == true {
            return "member of \(org.githubOrgs.joined(separator: " / "))"
        }
        if let user = users[key], let text {
            if let membership = user.orgs.first(where: { login in org.githubOrgs.contains { sameLogin($0, login) } }) {
                return "public member of \(membership)"
            }
            if let company = text.company, org.matches(company: company) {
                return "profile company: \(company)"
            }
            if let handle = text.bioHandle, org.matches(handle: handle) {
                return "profile bio: @\(handle)"
            }
            if let workplace = text.bioWorkplace(naming: org) {
                return "profile bio: at \(workplace)"
            }
            // A public email can be left over from a past job: it counts only when the company
            // field doesn't name another org.
            if let domain = user.profileEmailDomain, org.matches(emailDomain: domain), !text.namesOtherEmployer(than: org) {
                return "profile email @\(domain)"
            }
            if let domain = user.emailDomains.first(where: org.matches(emailDomain:)) {
                return "commit email @\(domain)"
            }
        }
        if let suffix = org.loginSuffixes.first(where: key.hasSuffix) {
            return "username ends with \(suffix)"
        }
        if let prefix = org.loginPrefixes.first(where: key.hasPrefix) {
            return "username starts with \(prefix)"
        }
        return nil
    }
}

// MARK: - Database

extension AppDatabase {
    /// Public profile email domains and bios, keyed by login; empty strings for none.
    func saveProfileExtras(_ extras: [String: (emailDomain: String, bio: String)]) async throws {
        try await writer.write { db in
            for (login, extra) in extras {
                try db.execute(
                    sql: "UPDATE userInfo SET profileEmailDomain = ?, bio = ? WHERE login = ?",
                    arguments: [extra.emailDomain, extra.bio, login]
                )
            }
        }
    }

    func saveMergedCounts(_ counts: [String: Int]) async throws {
        let now = Date()
        try await writer.write { db in
            for (login, count) in counts {
                try db.execute(
                    sql: "UPDATE userInfo SET mergedCount = ?, mergedFetchedAt = ? WHERE login = ?",
                    arguments: [count, now, login]
                )
            }
        }
    }

    func observeAffiliations() -> AsyncValueObservation<Affiliations> {
        ValueObservation
            .tracking(Self.fetchAffiliations)
            .removeDuplicates()
            .values(in: reader)
    }

    /// Everything known about affiliations, as it is now.
    func affiliations() async throws -> Affiliations {
        try await reader.read(Self.fetchAffiliations)
    }

    private static func fetchAffiliations(_ db: Database) throws -> Affiliations {
        let decoder = JSONDecoder()
        func meta<T: Decodable>(_ key: String) throws -> T? {
            try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key])
                .flatMap { try? decoder.decode(T.self, from: Data($0.utf8)) }
        }
        let members: [String: [String]] = try meta(Affiliations.membersKey) ?? [:]
        return try Affiliations(
            committers: meta(Affiliations.committersKey) ?? [:],
            codeOwners: meta(Affiliations.codeOwnersKey) ?? [:],
            members: Dictionary(uniqueKeysWithValues: members.compactMap { key, logins in
                Org(rawValue: key).map { ($0, Set(logins)) }
            }),
            collaborators: meta(Affiliations.collaboratorsKey) ?? [:],
            llmdMaintainers: meta(Affiliations.llmdMaintainersKey) ?? [:],
            users: Dictionary(uniqueKeysWithValues: UserInfo.fetchAll(db).map { ($0.login, $0) }),
            overrides: OrgOverride.order(Column("login")).fetchAll(db)
        )
    }

    /// Puts another device's affiliations in place of this one's, all at once (`BadgeShare`):
    /// what this device had worked out or set by hand goes.
    func replaceAffiliations(with snapshot: AffiliationSnapshot) async throws {
        let now = Date()
        try await writer.write { db in
            let encoder = JSONEncoder()
            func setMeta(_ key: String, _ value: some Encodable) throws {
                try db.execute(
                    sql: "INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                    arguments: [key, String(decoding: encoder.encode(value), as: UTF8.self)]
                )
            }
            try setMeta(Affiliations.committersKey, snapshot.committers)
            try setMeta(Affiliations.codeOwnersKey, snapshot.codeOwners)
            try setMeta(Affiliations.membersKey, snapshot.members)
            try setMeta(Affiliations.collaboratorsKey, snapshot.collaborators)
            try setMeta(Affiliations.llmdMaintainersKey, snapshot.llmdMaintainers)
            try UserInfo.deleteAll(db)
            for user in snapshot.users {
                try UserInfo(
                    login: user.login, company: user.company, orgs: user.orgs, emailDomains: user.emailDomains,
                    profileEmailDomain: user.profileEmailDomain, bio: user.bio, fetchedAt: now,
                    mergedCount: user.mergedCount, mergedFetchedAt: user.mergedCount == nil ? nil : now
                ).insert(db)
            }
            try OrgOverride.deleteAll(db)
            for override in snapshot.overrides {
                // An org this build doesn't know yet has no badge to show here.
                guard let org = Org(rawValue: override.org) else { continue }
                try OrgOverride(login: override.login, org: org, include: override.include).insert(db)
            }
        }
    }

    func userInfos() async throws -> [String: UserInfo] {
        try await reader.read { db in
            try Dictionary(uniqueKeysWithValues: UserInfo.fetchAll(db).map { ($0.login, $0) })
        }
    }

    func save(_ users: [UserInfo]) async throws {
        try await writer.write { db in
            for user in users {
                try user.upsert(db)
            }
        }
    }

    /// Saves and deletes manual affiliations in one transaction, so the badges change at once.
    func update(saving: [OrgOverride], deleting: [OrgOverride]) async throws {
        try await writer.write { db in
            for override in deleting { _ = try override.delete(db) }
            for override in saving { try override.upsert(db) }
        }
    }

    func setMetaJSON(_ key: String, _ value: some Encodable & Sendable) async throws {
        let data = try JSONEncoder().encode(value)
        try await setMeta(key, String(decoding: data, as: UTF8.self))
    }
}
