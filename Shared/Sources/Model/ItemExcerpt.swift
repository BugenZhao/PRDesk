import Foundation

/// The beginning of an item's description as a preview shows it, in a few lines of plain text.
enum ItemExcerpt {
    /// More than a preview's lines hold.
    private static let limit = 600

    /// What templates put before what there is to say, in lower case.
    private static let headings: Set<String> = [
        "overview", "motivation", "motivation.", "purpose", "summary", "problem", "description", "background",
        "the feature, motivation and pitch", "🚀 the feature, motivation and pitch",
        "describe the bug", "🐛 describe the bug",
    ]

    /// From GitHub's `bodyText`: past the leading headings, and in a bug report past the
    /// environment, which the template asks for first; lines joined, as the text wraps anew.
    static func make(from bodyText: String) -> String? {
        var lines = bodyText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.first?.localizedCaseInsensitiveContains("your current environment") == true,
           let bug = lines.firstIndex(where: { $0.count < 40 && $0.localizedCaseInsensitiveContains("describe the bug") })
        {
            lines.removeFirst(bug)
        }
        // "Requested by … · project thread" heads what agents write for someone.
        while let first = lines.first, headings.contains(first.lowercased()) || first.hasPrefix("Requested by ") {
            lines.removeFirst()
        }
        let text = lines.joined(separator: " ")
        return text.isEmpty ? nil : String(text.prefix(limit))
    }
}
