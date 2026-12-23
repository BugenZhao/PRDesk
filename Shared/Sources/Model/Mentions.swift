import Foundation

/// Who an @ in a comment may mean, and what is typed of one.
enum Mentions {
    /// The people an item involves, the likeliest first: its author, those who took part from the
    /// last to speak, its reviewers and assignees, and those asked for a review. Not the viewer, nor
    /// bots, nor teams (`@name` alone doesn't reach one).
    static func people(item: Item, detail: ItemDetail, viewer: String?) -> [String] {
        var spoke: [(login: String?, at: Date)] = []
        for entry in detail.entries where !entry.isAutomated {
            switch entry.kind {
            case .comment, .approved, .changesRequested, .reviewed, .merged, .closed, .reopened: spoke.append((entry.actor, entry.at))
            default: break
            }
            for reply in entry.reviewComments.flatMap({ $0.replies ?? [] }) where !reply.isAutomated { spoke.append((reply.actor, reply.at)) }
        }
        let logins = [item.author] + spoke.sorted { $0.at > $1.at }.map(\.login)
            + (item.reviews + item.advisoryReviews).map(\.login) + item.assignees
            + item.reviewRequests.filter { !$0.hasPrefix("team:") }
        var seen: Set<String> = []
        return logins.compactMap(\.self).filter { login in
            !sameLogin(login, viewer) && !Item.Event.isAutomationLogin(login) && seen.insert(login.lowercased()).inserted
        }
    }

    /// The @ being typed at `caret` (UTF-16, as text views count), at a line's end: where it begins,
    /// and what follows it. Not one in a word (an address) or after a backtick.
    static func typed(in text: String, caret: Int) -> (start: Int, name: String)? {
        let units = text.utf16
        guard caret <= units.count, let end = units.index(units.startIndex, offsetBy: caret, limitedBy: units.endIndex) else { return nil }
        guard end == units.endIndex || units[end] == 0x0A else { return nil }
        var index = end
        while index > units.startIndex {
            index = units.index(before: index)
            let unit = units[index]
            if unit == 0x40 { break }
            guard isNamePart(unit) else { return nil }
        }
        guard index < end, units[index] == 0x40 else { return nil }
        if index > units.startIndex {
            let before = units[units.index(before: index)]
            // `_`, `.`, `/` and a backtick, besides what a name has.
            guard !isNamePart(before), ![0x5F, 0x2E, 0x2F, 0x60, 0x40].contains(before) else { return nil }
        }
        return (units.distance(from: units.startIndex, to: index), String(text[units.index(after: index) ..< end]))
    }

    /// Those whose name goes on from what is typed. Nobody once it is someone's whole name.
    static func matches(_ name: String, in people: [String]) -> [String] {
        let name = name.lowercased()
        let matches = people.filter { $0.lowercased().hasPrefix(name) }
        return matches.contains { $0.count == name.count } ? [] : matches
    }

    private static func isNamePart(_ unit: UInt16) -> Bool {
        (0x30 ... 0x39).contains(unit) || (0x41 ... 0x5A).contains(unit) || (0x61 ... 0x7A).contains(unit) || unit == 0x2D
    }
}
