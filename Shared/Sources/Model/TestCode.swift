import Foundation

/// Which changed lines of a PR are tests, by vllm's own layout. Only what is surely a test counts as
/// one; everything else (docs, configs, benchmarks, mocks the code ships) is production.
///
/// - The `tests/` tree at the root, and `test_*.py` and `conftest.py` anywhere.
/// - Under `rust/`: `tests/` directories, `tests.rs`, `*_tests.rs` and `test_utils.rs` (vllm declares
///   each under `#[cfg(test)]` or a `test-util` feature).
/// - `fixtures/` directories anywhere.
/// - In any other `.rs` file, the lines of an item under `#[cfg(test)]` or `#[test]`: two thirds of
///   vllm's Rust tests are written inside the code they test. These are found in the patch alone, by
///   the item each hunk is in (GitHub heads a hunk with the last line before it at column 0, which in
///   a test module is `mod tests {`) and the items that start in it. Measured against the files
///   parsed whole, on vllm's 40 latest Rust commits, this agreed on 99.8% of the lines.
enum TestCode {
    /// The test lines of one changed file.
    struct Split: Equatable, Sendable {
        var additions = 0
        var deletions = 0
        /// The whole file is a test.
        var isTestFile = false
        /// The patch's lines (split at "\n", hunk headers included) that are test code.
        var lines: [Range<Int>] = []

        static let none = Split()
    }

    static func split(_ file: PullFile) -> Split {
        if isTestFile(file.filename) {
            return Split(additions: file.additions, deletions: file.deletions, isTestFile: true)
        }
        guard file.filename.hasSuffix(".rs"), let patch = file.patch else { return .none }
        return rustTests(inPatch: patch)
    }

    static func isTestFile(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard let name = parts.last else { return false }
        let dirs = parts.dropLast()
        if dirs.first == "tests" || dirs.contains("fixtures") { return true }
        if dirs.first == "rust" {
            if dirs.contains("tests") { return true }
            if name.hasSuffix(".rs"), isTestName(name.dropLast(3)) { return true }
        }
        return name.hasSuffix(".py") && (name.hasPrefix("test_") || name == "conftest.py")
    }

    /// The lines of a Rust patch that are in test items.
    static func rustTests(inPatch patch: String) -> Split {
        var split = Split()
        /// In a test item, as of the last line at column 0.
        var inTest = false
        /// Under a test attribute, its item not yet begun.
        var pending = false
        var start: Int?
        for (index, line) in patch.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            guard let mark = line.first else { continue }
            if mark == "@" {
                close(&start, at: index, into: &split)
                // "@@ -1,2 +3,4 @@ mod tests {"
                let context = line.dropFirst(2).firstRange(of: "@@").map { line[$0.upperBound...] } ?? ""
                inTest = isTestModule(context.drop { $0 == " " })
                pending = false
                continue
            }
            guard mark == "+" || mark == "-" || mark == " " else { continue }
            let code = line.dropFirst()
            /// A closer at column 0 ends the item it is the last line of (`}`, `];`), or goes on with
            /// it (`) -> Foo {`).
            var ends = false
            if let first = code.first, !first.isWhitespace, !code.hasPrefix("//"), !code.hasPrefix("/*") {
                if first == "}" || first == "]" || first == ")" {
                    ends = first == "}" || code.trimmingCharacters(in: .whitespaces).hasSuffix(";")
                } else if isTestAttribute(code) {
                    pending = true
                } else if isTestModule(code) {
                    inTest = true
                    pending = false
                } else if first != "#" {
                    inTest = pending
                    pending = false
                }
            }
            if inTest || pending {
                if start == nil { start = index }
                if mark == "+" { split.additions += 1 } else if mark == "-" { split.deletions += 1 }
            } else {
                close(&start, at: index, into: &split)
            }
            if ends { inTest = false }
        }
        close(&start, at: Int.max, into: &split)
        return split
    }

    private static func close(_ start: inout Int?, at end: Int, into split: inout Split) {
        guard let first = start else { return }
        split.lines.append(first ..< end)
        start = nil
    }

    /// `mod tests {`, `pub(crate) mod http_tests;`: a module named as tests.
    static func isTestModule(_ code: Substring) -> Bool {
        var rest = code
        if rest.hasPrefix("pub") {
            rest = rest.dropFirst(3)
            if rest.first == "(", let close = rest.firstIndex(of: ")") { rest = rest[rest.index(after: close)...] }
            rest = rest.drop { $0 == " " }
        }
        guard rest.hasPrefix("mod ") else { return false }
        let name = rest.dropFirst(4).prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        return isTestName(name)
    }

    /// `tests`, `http_tests`, `test_utils`: vllm gates every module so named with `cfg(test)`.
    private static func isTestName(_ name: Substring) -> Bool {
        name == "tests" || name == "test" || name.hasPrefix("test_") || name.hasSuffix("_tests") || name.hasSuffix("_test")
    }

    /// `#[test]`, `#[tokio::test(…)]`, `#[cfg(test)]`, `#[cfg(all(test, …))]`, and a `cfg` of tests or
    /// a `test-util` feature only.
    static func isTestAttribute(_ code: Substring) -> Bool {
        guard code.hasPrefix("#["), let end = code.lastIndex(of: "]") else { return false }
        let body = String(code[code.index(code.startIndex, offsetBy: 2) ..< end].filter { !$0.isWhitespace })
        let path = body.prefix { $0 != "(" }
        if path.split(separator: "::").last == "test" { return true }
        guard path == "cfg", body.hasPrefix("cfg("), body.hasSuffix(")") else { return false }
        let condition = body.dropFirst(4).dropLast()
        if condition.hasPrefix("all(test,") { return true }
        let testOnly: Set<Substring> = ["test", "feature=\"test-util\"", "feature=\"test-utils\""]
        if condition.hasPrefix("any("), condition.hasSuffix(")") {
            return condition.dropFirst(4).dropLast().split(separator: ",").allSatisfy(testOnly.contains)
        }
        return testOnly.contains(condition)
    }
}

/// How many of a PR's changed lines are tests (`TestCode`), counted from its files at a head
/// commit: what the list takes off the PR's size. Counted where the files are fetched anyway (the
/// Files tab) and, on the Mac, with the details it prefetches; kept until the PR is pushed to.
struct TestLines: Codable, Hashable, Sendable {
    var itemID: String
    var head: String
    var additions: Int
    var deletions: Int
}

extension TestCode {
    /// The test lines of a PR's files at `head`.
    static func lines(of files: [PullFile], itemID: String, head: String) -> TestLines {
        var lines = TestLines(itemID: itemID, head: head, additions: 0, deletions: 0)
        for file in files {
            let split = split(file)
            lines.additions += split.additions
            lines.deletions += split.deletions
        }
        return lines
    }
}
