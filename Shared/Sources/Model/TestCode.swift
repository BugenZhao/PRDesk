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
        /// Changed lines outside the tests with nothing in them: before a test module added, say.
        var blankOthers = 0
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

    /// The lines of a Rust patch that are in test items. Read as UTF-8 bytes, a line at a time:
    /// only a line at column 0 that may be a test attribute or module is made a string to look at.
    /// Patches run to megabytes (about 20 MB/s on a Mac as `Character`s; 10 times that as bytes).
    static func rustTests(inPatch patch: String) -> Split {
        var patch = patch
        patch.makeContiguousUTF8()
        return patch.utf8.withContiguousStorageIfAvailable(rustTests(in:)) ?? Split()
    }

    private static func rustTests(in bytes: UnsafeBufferPointer<UInt8>) -> Split {
        var split = Split()
        /// In a test item, as of the last line at column 0.
        var inTest = false
        /// Under a test attribute, its item not yet begun.
        var pending = false
        var start: Int?
        var index = -1
        var lineStart = 0
        let count = bytes.count
        while lineStart <= count {
            var lineEnd = lineStart
            while lineEnd < count, bytes[lineEnd] != Byte.newline { lineEnd += 1 }
            defer { lineStart = lineEnd + 1 }
            index += 1
            guard lineStart < lineEnd else { continue }
            let mark = bytes[lineStart]
            if mark == Byte.at {
                close(&start, at: index, into: &split)
                // "@@ -1,2 +3,4 @@ mod tests {"
                let header = Substring(decoding: UnsafeBufferPointer(rebasing: bytes[lineStart ..< lineEnd]), as: UTF8.self)
                let context = header.dropFirst(2).firstRange(of: "@@").map { header[$0.upperBound...] } ?? ""
                inTest = isTestModule(context.drop { $0 == " " })
                pending = false
                continue
            }
            guard mark == Byte.plus || mark == Byte.minus || mark == Byte.space else { continue }
            let code = lineStart + 1
            /// A closer at column 0 ends the item it is the last line of (`}`, `];`), or goes on with
            /// it (`) -> Foo {`).
            var ends = false
            if code < lineEnd, !Byte.isWhitespace(bytes[code]), !Byte.startsComment(bytes, at: code, end: lineEnd) {
                let first = bytes[code]
                if first == Byte.closeBrace || first == Byte.closeBracket || first == Byte.closeParen {
                    var last = lineEnd - 1
                    while last > code, Byte.isWhitespace(bytes[last]) { last -= 1 }
                    ends = first == Byte.closeBrace || bytes[last] == Byte.semicolon
                } else if first == Byte.hash {
                    if isTestAttribute(text(bytes, code ..< lineEnd)) { pending = true }
                } else if (first == Byte.m || first == Byte.p), isTestModule(text(bytes, code ..< lineEnd)) {
                    inTest = true
                    pending = false
                } else {
                    inTest = pending
                    pending = false
                }
            }
            if inTest || pending {
                if start == nil { start = index }
                if mark == Byte.plus { split.additions += 1 } else if mark == Byte.minus { split.deletions += 1 }
            } else {
                close(&start, at: index, into: &split)
                if mark != Byte.space, (code ..< lineEnd).allSatisfy({ Byte.isWhitespace(bytes[$0]) }) { split.blankOthers += 1 }
            }
            if ends { inTest = false }
        }
        close(&start, at: Int.max, into: &split)
        return split
    }

    private static func text(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> Substring {
        Substring(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)
    }

    private enum Byte {
        static let newline = UInt8(ascii: "\n"), at = UInt8(ascii: "@"), plus = UInt8(ascii: "+"), minus = UInt8(ascii: "-")
        static let space = UInt8(ascii: " "), hash = UInt8(ascii: "#"), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*")
        static let closeBrace = UInt8(ascii: "}"), closeBracket = UInt8(ascii: "]"), closeParen = UInt8(ascii: ")")
        static let semicolon = UInt8(ascii: ";"), m = UInt8(ascii: "m"), p = UInt8(ascii: "p")

        static func isWhitespace(_ byte: UInt8) -> Bool {
            byte == space || (byte >= 0x09 && byte <= 0x0D)
        }

        /// `//` or `/*` at `index`.
        static func startsComment(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int, end: Int) -> Bool {
            bytes[index] == slash && index + 1 < end && (bytes[index + 1] == slash || bytes[index + 1] == star)
        }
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
