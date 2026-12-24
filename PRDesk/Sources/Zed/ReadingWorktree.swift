import AppKit

/// Where in a PR's code to be in Zed: a commit, and a file of it with the line being read.
struct CodePlace: Sendable {
    var commit: String
    /// None for the repository as a whole.
    var path: String?
    var line: Int?
}

/// The one git worktree PRs are read in with Zed (SPEC §6), on this Mac or on a host Zed opens
/// over ssh: switched to a PR's commit, then shown at the line being read.
struct ReadingWorktree: Sendable {
    /// What ssh is given, with the user and the port of the setting; nil on this Mac.
    private var host: URLComponents?
    private var directory: String

    /// The setting's key: `ssh://host/path`, or a path on this Mac.
    static let settingKey = "readingWorktree"

    static var setting: String {
        (UserDefaults.standard.string(forKey: settingKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum Failure: LocalizedError {
        case badSetting(String)
        case noZed
        case failed(String)

        var errorDescription: String? {
            switch self {
            case let .badSetting(setting): "The reading worktree in Settings is neither ssh://host/path nor a full path: \(setting)"
            case .noZed: "Zed isn't installed."
            case let .failed(message): message
            }
        }
    }

    init(_ setting: String) throws {
        if setting.hasPrefix("ssh://") {
            guard let url = URLComponents(string: setting), let host = url.host, !host.isEmpty, url.path.count > 1,
                  url.password == nil, url.query == nil, url.fragment == nil
            else { throw Failure.badSetting(setting) }
            self.host = url
            directory = url.path
        } else {
            directory = (setting as NSString).expandingTildeInPath
            guard directory.hasPrefix("/") else { throw Failure.badSetting(setting) }
        }
        while directory.count > 1, directory.hasSuffix("/") { directory.removeLast() }
        host?.path = directory
    }

    /// Switches the worktree to a commit of a repository (`owner/name`), fetched unless it is there
    /// already, and shows the place in Zed. Blocks until both are done.
    @concurrent
    func show(_ place: CodePlace, repo: String) async throws {
        guard let zed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.zed.Zed") else { throw Failure.noZed }
        let script = checkOutScript(commit: place.commit, repo: repo)
        if let host {
            var arguments = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=15"]
            if let port = host.port { arguments += ["-p", String(port)] }
            let name = host.host ?? ""
            // One argument: ssh gives it to the login shell there, whichever that is.
            arguments += ["--", host.user.map { "\($0)@\(name)" } ?? name, "sh -c \(Self.quoted(script))"]
            try Self.run(URL(filePath: "/usr/bin/ssh"), arguments)
        } else {
            try Self.run(URL(filePath: "/bin/sh"), ["-c", script])
        }
        // The folder too: with it Zed goes to the window that has it, or opens one.
        var targets = [location(nil)]
        if let path = place.path { targets.append(location(path) + (place.line.map { ":\($0)" } ?? "")) }
        try Self.run(zed.appending(path: "Contents/MacOS/cli"), targets)
    }

    /// Only a worktree on no branch is taken, as the reading one is made: the setting pointed at
    /// one that is worked in would otherwise take it off its branch. What was changed by hand in
    /// the way of the switch makes git refuse it.
    private func checkOutScript(commit: String, repo: String) -> String {
        let (directory, commit) = (Self.quoted(directory), Self.quoted(commit))
        return """
        cd \(directory) || exit
        if branch=$(git symbolic-ref --quiet --short HEAD); then
          echo "It is on the branch $branch: make a worktree for reading alone, with git worktree add --detach." >&2
          exit 1
        fi
        [ "$(git rev-parse HEAD)" = \(commit) ] && exit 0
        git cat-file -e \(commit)'^{commit}' 2>/dev/null ||
          git fetch --quiet --no-tags \(Self.quoted("https://github.com/\(repo).git")) \(commit) || exit
        git checkout --quiet --detach \(commit)
        """
    }

    /// A file of the worktree as Zed's CLI takes it, or the worktree itself.
    private func location(_ path: String?) -> String {
        let file = path.map { "\(directory)/\($0)" } ?? directory
        guard var url = host else { return file }
        url.path = file
        return url.string ?? file
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    private static func run(_ executable: URL, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        // An app has the system's folders alone; git and what an ssh configuration runs may be here.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        process.environment = environment
        let stderr = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderr
        try process.run()
        let said = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus != 0 else { return }
        let message = said.trimmingCharacters(in: .whitespacesAndNewlines)
        throw Failure.failed(message.isEmpty ? "\(executable.lastPathComponent) exited with status \(process.terminationStatus)." : message)
    }
}
