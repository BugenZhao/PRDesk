import CryptoKit
import Foundation

/// The changed files as the files page shows them.
enum FilesDocument {
    private struct Document: Encodable {
        var key: String
        /// The PR's own link, which tells links to it from links elsewhere.
        var url: String
        /// The PR and what of it is shown, over the lines copied as a diff.
        var source: String
        var files: [File]
    }

    private struct File: Encodable {
        var name: String
        var previous: String?
        /// Classes of the status symbol.
        var symbol: String
        var additions: Int
        var deletions: Int
        var patch: String?
        var url: String
        /// It starts folded (`FileFolding`).
        var folded: Bool?
        /// The whole file is a test (`TestCode`).
        var test: Bool?
        /// Otherwise, its test lines: counts, and the patch's lines as `[start, end)` pairs.
        var testAdditions: Int?
        var testDeletions: Int?
        var testLines: [[Int]]?
        /// They are folded (`FileFolding`).
        var foldsTests: Bool?
    }

    /// The page's JSON, with what of the change is tests.
    struct Rendered: Sendable {
        var payload: String
        var changes: [ChangedFile] = []
        var testAdditions = 0
        var testDeletions = 0
    }

    /// JSON for `PRDesk.renderFiles`; built off the main thread, as patches can run to megabytes.
    /// - Parameters:
    ///   - source: the PR and what of it these are, as text (`owner/repo#1 @ 0123abc`).
    ///   - filesURL: the GitHub page the files link to.
    @concurrent
    static func payload(_ files: [PullFile], key: String, pullURL: String, source: String, filesURL: String) async -> Rendered {
        var rendered = Rendered(payload: "{}")
        let splits = files.map(TestCode.split)
        rendered.changes = FileFolding.fold(zip(files, splits).map { ChangedFile($0, split: $1) }) { files[$0].patch }
        let entries = files.indices.map { index in
            let (file, split) = (files[index], splits[index])
            rendered.testAdditions += split.additions
            rendered.testDeletions += split.deletions
            let inline = !split.isTestFile && !split.lines.isEmpty
            return File(
                name: file.filename, previous: file.previousFilename, symbol: symbol(for: file.status),
                additions: file.additions, deletions: file.deletions, patch: file.patch,
                url: url(of: file.filename, in: filesURL),
                folded: rendered.changes[index].startsFolded ? true : nil,
                test: split.isTestFile ? true : nil,
                testAdditions: inline ? split.additions : nil, testDeletions: inline ? split.deletions : nil,
                testLines: inline ? split.lines.map { [$0.lowerBound, min($0.upperBound, Int(Int32.max))] } : nil,
                foldsTests: rendered.changes[index].foldsTests ? true : nil
            )
        }
        let document = Document(key: key, url: pullURL, source: source, files: entries)
        rendered.payload = (try? String(decoding: JSONEncoder().encode(document), as: UTF8.self)) ?? "{}"
        return rendered
    }

    /// A file's place on GitHub's page of the changes, whose anchor is the SHA-256 of its path.
    static func url(of path: String, in filesURL: String) -> String {
        "\(filesURL)#diff-" + SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func symbol(for status: String) -> String {
        switch status {
        case "added": "s-plus-square c-green"
        case "removed": "s-minus-square c-red"
        case "renamed", "copied": "s-arrow-right-square c-blue"
        default: "s-square-and-pencil c-orange"
        }
    }
}
