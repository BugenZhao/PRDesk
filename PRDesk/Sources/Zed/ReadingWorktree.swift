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
            try Self.runOverSSH(script, on: host)
        } else {
            try Self.run(URL(filePath: "/bin/sh"), ["-c", script]).check()
        }
        // The folder too: with it Zed goes to the window that has it, or opens one.
        var targets = [location(nil)]
        if let path = place.path { targets.append(location(path) + (place.line.map { ":\($0)" } ?? "")) }
        try Self.run(zed.appending(path: "Contents/MacOS/cli"), targets).check()
    }

    // MARK: Over ssh

    private static let ssh = URL(filePath: "/usr/bin/ssh")

    /// Making a connection is most of the wait (3 s of 5 to a host 0.2 s away), so it is kept for an
    /// hour after its last use. One that has died (the Mac slept, or changed networks) is noticed in
    /// some 10 s, by the messages that keep it alive, and made again. The script can run twice.
    private static func runOverSSH(_ script: String, on host: URLComponents) throws {
        let name = host.host ?? ""
        let destination = host.user.map { "\($0)@\(name)" } ?? name
        let socket = socketPrefix + String(UInt32(truncatingIfNeeded: "\(destination):\(host.port ?? 0)".hashValue), radix: 36)
        var arguments = [
            "-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2",
            "-o", "ControlMaster=auto", "-o", "ControlPersist=3600", "-o", "ControlPath=\(socket)",
        ]
        if let port = host.port { arguments += ["-p", String(port)] }
        // One argument: ssh gives it to the login shell there, whichever that is.
        arguments += ["--", destination, "sh -c \(quoted(script))"]
        let isKept = FileManager.default.fileExists(atPath: socket)
        var result = try run(ssh, arguments)
        // 255 is ssh's own failure, not the script's.
        if result.status == 255, isKept {
            closeConnection(socket)
            result = try run(ssh, arguments)
        }
        try result.check()
    }

    /// The sockets of the connections kept, this copy of the app's alone. In the user's own temporary
    /// folder and short: a socket's path has room for 104 characters, 17 of which ssh adds itself.
    private static let socketPrefix = NSTemporaryDirectory() + "prdesk-\(ProcessInfo.processInfo.processIdentifier)-"

    /// Ends the connections kept, as the app quits.
    static func closeConnections() {
        let prefix = URL(filePath: socketPrefix)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: prefix.deletingLastPathComponent().path)) ?? []
        for name in names where name.hasPrefix(prefix.lastPathComponent) {
            closeConnection(prefix.deletingLastPathComponent().appending(path: name).path)
        }
    }

    /// Asks the ssh process behind a socket to exit, which takes no request to the host (its name
    /// here is only what the command line needs).
    private static func closeConnection(_ socket: String) {
        _ = try? run(ssh, ["-F", "none", "-o", "ControlPath=\(socket)", "-O", "exit", "kept"])
    }

    // MARK: The worktree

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

    private struct Outcome {
        var command: String
        var status: Int32
        var message: String

        func check() throws {
            guard status != 0 else { return }
            throw Failure.failed(message.isEmpty ? "\(command) exited with status \(status)." : message)
        }
    }

    private static func run(_ executable: URL, _ arguments: [String]) throws -> Outcome {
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
        return Outcome(
            command: executable.lastPathComponent, status: process.terminationStatus,
            message: said.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
