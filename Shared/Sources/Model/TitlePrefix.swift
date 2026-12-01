import Foundation

/// Leading tags of a PR or issue title, shown dimmed so the subject stands out:
/// `[Core][Bugfix] `, `[Bug]: `, `fix(rust/chat): `, `feat: `, `Rust Frontend: `.
enum TitlePrefix {
    static func split(_ title: String) -> (prefix: Substring, rest: Substring) {
        var index = title.startIndex
        if let match = title.prefixMatch(of: /(?:\[[^\]\n]{1,40}\]\s*)+(?::\s+)?/) {
            // Issue templates write "[Bug]: …"; the colon belongs to the prefix.
            index = match.range.upperBound
        } else if let match = title.prefixMatch(of: /[A-Za-z][\w .\/-]{0,24}(?:\([^)\n]{1,40}\))?!?:\s+/) {
            // A short label before ": ", optionally with a "(scope)" and "!". Only without brackets:
            // after "[Bug]: " a colon is part of the subject ("System crash: …").
            index = match.range.upperBound
        }
        // Never dim the whole title.
        guard index < title.endIndex else { return ("", title[...]) }
        return (title[..<index], title[index...])
    }
}

extension TitlePrefix {
    /// Short forms of common tags, from the tags of vLLM's commits and of the items here. Matched
    /// ignoring case, spaces, `-` and `_` ("RustFrontend", "rust-frontend"); a tag that maps to
    /// itself is kept as it is.
    private static let abbreviations: [String: String] = [
        "rust frontend": "RF",
        "bugfix": "Fix",
        "frontend": "FE",
        "feature": "Feat",
        "performance": "Perf",
        "benchmark": "Bench",
        "security": "Sec",
        "spec decode": "SD",
        "metrics": "Metr",
        "kernel": "Kern",
        "ci/build": "CI",
        "docs": "Doc",
        "refactor": "Refac",
        "model runner v2": "MRV2",
        "quantization": "Quant",
        "attention": "Attn",
        "multimodal": "MM",
        "kv offload": "KVO",
        "kv connector": "KVC",
        "structured output": "SO",
        "structured outputs": "SO",
        "hardware": "HW",
        "moe refactor": "MoE Ref",
        "torch.compile": "compile",
        "pooling": "Pool",
        "auxoutput": "Aux",
        "observability": "Obs",
        "renderer": "Render",
        "tests": "Test",
        "tool parser": "Tool Parser",
    ]

    private static let lookup = Dictionary(abbreviations.map { (squashed($0.key), $0.value) }) { first, _ in first }

    private static func squashed(_ tag: some StringProtocol) -> String {
        String(tag.lowercased().filter { $0 != " " && $0 != "-" && $0 != "_" })
    }

    /// A tag's short form: from the table, else the initials of a tag of several plain words
    /// ("Spec Decode" → "SD"), else the tag itself.
    static func abbreviate(tag: Substring) -> String {
        let tag = tag.trimmingCharacters(in: .whitespaces)
        if let short = lookup[squashed(tag)] { return short }
        let words = tag.split(separator: " ")
        if words.count > 1, words.allSatisfy({ $0.allSatisfy(\.isLetter) }) {
            return String(words.compactMap(\.first)).uppercased()
        }
        return tag
    }

    private static var bracketed: Regex<(Substring, Substring)> { /\[([^\]\n]+)\]/ }

    /// The prefix with its tags shortened, e.g. "[Rust Frontend][Bugfix] " → "[RF][Fix] " and
    /// "fix(rust): " → "fix: "; nil when that saves nothing.
    static func abbreviate(_ prefix: Substring) -> String? {
        let short: String
        if prefix.hasPrefix("[") {
            let tags = prefix.matches(of: bracketed).map { "[\(abbreviate(tag: $0.1))]" }
            short = tags.joined() + " "
        } else if let match = prefix.prefixMatch(of: /([A-Za-z][\w .\/-]*?)(?:\([^)\n]*\))?!?:\s+/) {
            short = abbreviate(tag: match.1) + ": "
        } else {
            return nil
        }
        return short.count < prefix.count ? short : nil
    }

    /// The title as a row shows it after the area's tag (`Area.tag`): without the tags that one
    /// stands for, e.g. "[Rust Frontend][gRPC] Stream…" → "Stream…" and
    /// "[Bugfix][Rust Frontend] Prevent…" → "[Bugfix] Prevent…".
    static func title(_ title: String, after area: Area) -> String {
        let (prefix, rest) = split(title)
        guard prefix.hasPrefix("[") else {
            let label = prefix.trimmingCharacters(in: .whitespaces)
            return label.hasSuffix(":") && area.stands(for: label.dropLast()) ? String(rest) : title
        }
        let tags = prefix.matches(of: bracketed)
        let kept = tags.filter { !area.stands(for: $0.1) }
        guard let last = tags.last, kept.count < tags.count else { return title }
        return kept.isEmpty ? String(rest) : kept.map(\.0).joined() + prefix[last.range.upperBound...] + rest
    }

    /// A tag as it is and as it is shortened: the same where it has no shorter form, and nothing
    /// in short for what the short forms leave out.
    struct TagForms: Equatable {
        let short: String
        let full: String
    }

    /// The title's tags one by one, and the rest of it: for one form going over into the other.
    /// Nil where the two are the same. The short form is also without the tags `area`'s tag stands
    /// for, where the narrower rows have that; the full one is only so with `fullTags`.
    static func tagForms(_ title: String, after area: Area? = nil, fullTags: Bool = true) -> (tags: [TagForms], rest: String)? {
        let (prefix, rest) = split(title)
        func trimmed(_ text: some StringProtocol) -> String { text.trimmingCharacters(in: .whitespaces) }
        let whole = trimmed(prefix)
        let short = trimmed(abbreviate(prefix) ?? String(prefix))
        func isGone(_ tag: Substring) -> Bool { area?.stands(for: tag) == true }

        let matches = whole.matches(of: bracketed)
        let joined = matches.map(\.0).joined()
        var tags: [TagForms]
        if matches.isEmpty || !whole.hasPrefix(joined) {
            // Not in brackets ("fix(rust): "), or with spaces between them, which the short form drops.
            let shown = area.map { self.title(title, after: $0) } ?? title
            let left = shown.hasSuffix(rest) ? shown.dropLast(rest.count) : prefix
            tags = [TagForms(short: trimmed(abbreviate(left) ?? String(left)), full: fullTags ? whole : short)]
        } else {
            tags = matches.map { match in
                let short = "[\(abbreviate(tag: match.1))]"
                return TagForms(short: isGone(match.1) ? "" : short, full: fullTags ? String(match.0) : short)
            }
            if fullTags, whole != joined {
                // The colon after an issue template's tags.
                tags.append(TagForms(short: "", full: String(whole.dropFirst(joined.count))))
            }
        }
        guard tags.contains(where: { $0.short != $0.full }) else { return nil }
        // The space before the rest goes with the last of the tags.
        guard tags.allSatisfy(\.short.isEmpty) else { return (tags, " " + rest) }
        return (tags + [TagForms(short: "", full: " ")], String(rest))
    }
}
