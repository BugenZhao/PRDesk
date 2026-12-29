import Foundation

/// A changed file with what of it is tests (`TestCode`), as the file tree and the diff list it.
struct ChangedFile: Identifiable, Hashable, Sendable {
    let path: String
    let previousPath: String?
    /// `added`, `removed`, `modified`, `renamed`, …
    let status: String
    let additions: Int
    let deletions: Int
    /// The whole file is a test.
    let isTest: Bool
    let testAdditions: Int
    let testDeletions: Int
    /// The whole file is a test, or nothing but the tests in it changed.
    let changesOnlyTests: Bool
    /// The diff starts with it folded (`FileFolding`).
    var startsFolded = false
    /// The tests in it are folded where the diff shows it (`FileFolding`).
    var foldsTests = false

    var id: String { path }
    var name: String { path.split(separator: "/").last.map(String.init) ?? path }
    var productionAdditions: Int { additions - testAdditions }
    var productionDeletions: Int { deletions - testDeletions }

    init(_ file: PullFile, split: TestCode.Split) {
        path = file.filename
        previousPath = file.previousFilename
        status = file.status
        additions = file.additions
        deletions = file.deletions
        isTest = split.isTestFile
        testAdditions = split.additions
        testDeletions = split.deletions
        let tests = split.additions + split.deletions
        changesOnlyTests = split.isTestFile || (tests > 0 && additions + deletions - tests == split.blankOthers)
    }
}

/// Which files a diff starts with folded in the Mac's focus (elsewhere all are): what a review
/// seldom reads line by line. The rest is open, as on GitHub, whose own limits are near these.
/// And which have the tests inside them folded, wherever they are open. (In vllm's 243 latest Rust
/// commits, 530 files had such tests changed, 526 of them in one run of lines, 44% of their diffs.)
enum FileFolding {
    /// Changed lines past which a file is folded, without the tests folded in it. (Of the changed
    /// files that aren't tests in 22 of the desk's PRs, half have 12 or fewer and 98% no more than
    /// this.)
    static let lineLimit = 400

    /// Folds tests, generated and deleted files, files only moved, those with no diff to show and
    /// the very long; not the tests of a PR that is nothing else. A file with nothing but its tests
    /// changed is folded as a test file is, and shows them once opened.
    static func fold(_ files: [ChangedFile], patches: (Int) -> String?) -> [ChangedFile] {
        let isOnlyTests = files.allSatisfy { $0.changesOnlyTests || isGenerated($0.path) }
        return files.enumerated().map { index, file in
            var file = file
            file.foldsTests = !file.changesOnlyTests && file.testAdditions + file.testDeletions > 0
            let shown = file.foldsTests ? file.productionAdditions + file.productionDeletions : file.additions + file.deletions
            file.startsFolded = (file.changesOnlyTests && !isOnlyTests) || isGenerated(file.path) || file.status == "removed"
                || patches(index) == nil || shown > lineLimit
            return file
        }
    }

    /// Written by a tool, by its name: vllm has no `.gitattributes` to say so.
    static func isGenerated(_ path: String) -> Bool {
        let name = path.split(separator: "/").last ?? ""
        if name.hasSuffix(".lock") || ["package-lock.json", "pnpm-lock.yaml", "npm-shrinkwrap.json", "go.sum"].contains(name) { return true }
        if [".min.js", ".min.css", ".snap", ".pb.go", "_pb2.py", "_pb2.pyi", "_pb2_grpc.py"].contains(where: name.hasSuffix) { return true }
        // Compiled from the `.in` files beside them.
        return path.hasPrefix("requirements/test/") && name.hasSuffix(".txt")
    }
}

/// The changed files by folder, in the diff's own order: GitHub lists files by path, so a folder's
/// are together, and the tree can follow the diff down the page.
struct FileTree: Equatable, Sendable {
    struct Folder: Equatable, Sendable {
        /// Its name, with those of the folders in it as long as each holds nothing else.
        var name: String
        var path: String
        var children: [Node]
        /// Without tests.
        var additions = 0
        var deletions = 0
        /// Nothing but tests in it.
        var isTest = true
    }

    enum Node: Equatable, Identifiable, Sendable {
        case folder(Folder)
        case file(ChangedFile)

        /// A file's is its path; no path ends in a slash.
        var id: String {
            switch self {
            case let .folder(folder): folder.path + "/"
            case let .file(file): file.path
            }
        }
    }

    /// How much of a folder has been viewed, once that is all that isn't tests.
    enum FolderViewed: Equatable, Sendable {
        case all
        /// All but this many tests.
        case allButTests(Int)
    }

    let nodes: [Node]

    /// - Parameter filter: keeps the files with this in their path, whatever the case.
    init(_ files: [ChangedFile], filter: String = "") {
        let filter = filter.trimmingCharacters(in: .whitespaces)
        let files = filter.isEmpty ? files : files.filter { $0.path.localizedCaseInsensitiveContains(filter) }
        nodes = Self.nodes(files[...], depth: 0)
    }

    /// The folders viewed, by path, going by every file in them. One of nothing but tests is so only
    /// once they all are.
    static func viewedFolders(_ files: [ChangedFile], isViewed: (ChangedFile) -> Bool) -> [String: FolderViewed] {
        var tests: [String: (left: Int, isAll: Bool)] = [:]
        var unviewed: Set<String> = []
        for file in files {
            let isViewed = isViewed(file)
            var path = file.path[...]
            while let slash = path.lastIndex(of: "/") {
                path = path[..<slash]
                let folder = String(path)
                var count = tests[folder] ?? (0, true)
                if !file.isTest { count.isAll = false }
                if !isViewed {
                    if file.isTest { count.left += 1 } else { unviewed.insert(folder) }
                }
                tests[folder] = count
            }
        }
        return tests.compactMapValues { $0.left == 0 ? .all : $0.isAll ? nil : .allButTests($0.left) }
            .filter { !unviewed.contains($0.key) }
    }

    /// The nodes of files that share their first `depth` folders.
    private static func nodes(_ files: ArraySlice<ChangedFile>, depth: Int) -> [Node] {
        var nodes: [Node] = []
        var index = files.startIndex
        while index < files.endIndex {
            let parts = files[index].path.split(separator: "/")
            guard parts.count > depth + 1 else {
                nodes.append(.file(files[index]))
                index += 1
                continue
            }
            let path = parts[...depth].joined(separator: "/")
            let end = files[index...].firstIndex { !$0.path.hasPrefix(path + "/") } ?? files.endIndex
            let inside = files[index ..< end]
            var folder = Folder(name: String(parts[depth]), path: path, children: Self.nodes(inside, depth: depth + 1))
            for file in inside {
                folder.additions += file.productionAdditions
                folder.deletions += file.productionDeletions
                if !file.isTest { folder.isTest = false }
            }
            // A folder with one folder in it and nothing else: both in one row.
            if folder.children.count == 1, case let .folder(only) = folder.children[0] {
                folder.name += "/" + only.name
                folder.path = only.path
                folder.children = only.children
            }
            nodes.append(.folder(folder))
            index = end
        }
        return nodes
    }
}
