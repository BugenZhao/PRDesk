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
    /// already, and shows the place in Zed, saying each step as it comes to it. Blocks until both are done.
    @concurrent
    func show(_ place: CodePlace, repo: String, step: @escaping @Sendable (String) -> Void) async throws {
        guard let zed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.zed.Zed") else { throw Failure.noZed }
        let script = checkOutScript(commit: place.commit, repo: repo)
        if let host {
            try Self.runOverSSH(script, on: host, step: step)
        } else {
            try Self.run(URL(filePath: "/bin/sh"), ["-c", script], step: step).check()
        }
        step("Opening in Zed")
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
    private static func runOverSSH(_ script: String, on host: URLComponents, step: (String) -> Void) throws {
        let name = host.host ?? ""
        step("Connecting to \(name)")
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
        var result = try run(ssh, arguments, step: step)
        // 255 is ssh's own failure, not the script's.
        if result.status == 255, isKept {
            step("Connection lost, reconnecting")
            closeConnection(socket)
            result = try run(ssh, arguments, step: step)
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
    /// the way of the switch makes git refuse it. Says its steps for `Progress`, which reads git's
    /// own words, hence the locale; with `--quiet`, a fetch leaves out how much it has received.
    private func checkOutScript(commit: String, repo: String) -> String {
        let (directory, commit) = (Self.quoted(directory), Self.quoted(commit))
        return """
        export LC_ALL=C
        step() { echo "\(Progress.marker)$1" >&2; }
        step 'Checking the worktree'
        cd \(directory) || exit
        if branch=$(git symbolic-ref --quiet --short HEAD); then
          echo "It is on the branch $branch: make a worktree for reading alone, with git worktree add --detach." >&2
          exit 1
        fi
        [ "$(git rev-parse HEAD)" = \(commit) ] && exit 0
        if ! git cat-file -e \(commit)'^{commit}' 2>/dev/null; then
          step 'Fetching from GitHub'
          git fetch --progress --no-tags \(Self.quoted("https://github.com/\(repo).git")) \(commit) || exit
        fi
        step 'Switching files'
        git checkout --quiet --progress --detach \(commit)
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
        /// The script's step it ended at, if it came to one.
        var step: String?
        var message: String

        func check() throws {
            guard status != 0 else { return }
            let reason = message.isEmpty ? "\(command) exited with status \(status)." : message
            throw Failure.failed(step.map { "\($0) failed.\n\(reason)" } ?? reason)
        }
    }

    /// What a command says on its way, line by line: the script's steps and git's percentages,
    /// which are passed on, and the rest, the message should it fail.
    private struct Progress {
        static let marker = "prdesk-step: "
        /// Git's counts worth showing, by what to call them. The server's own ("remote: Counting
        /// objects") are over at once, and one number going up twice says nothing.
        private static let counts = [
            "Receiving objects": "Fetching from GitHub", "Resolving deltas": "Resolving deltas",
            "Updating files": "Switching files",
        ]

        /// The script's last step.
        private(set) var step: String?
        private(set) var message: [String] = []
        private var current: String?

        /// Takes a line, and returns the step it says, if that is another.
        mutating func take(_ line: String) -> String? {
            let step: String
            if line.hasPrefix(Self.marker) {
                step = String(line.dropFirst(Self.marker.count))
                self.step = step
                // What went well before has no part in a failure after it.
                message = []
            } else if let count = line.firstMatch(of: /^(remote: )?([A-Z][a-z ]+): +(\d+)% \(/) {
                guard count.1 == nil, let name = Self.counts[String(count.2)] else { return nil }
                step = "\(name) \(count.3)%"
            } else {
                message.append(line)
                return nil
            }
            guard step != current else { return nil }
            current = step
            return step
        }
    }

    private static func run(_ executable: URL, _ arguments: [String], step: (String) -> Void = { _ in }) throws -> Outcome {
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
        var progress = Progress()
        func take(_ line: Data) {
            if let new = progress.take(String(decoding: line, as: UTF8.self)) { step(new) }
        }
        var rest = Data()
        while case let data = stderr.fileHandleForReading.availableData, !data.isEmpty {
            rest += data
            // Git writes a count over the one before, with a carriage return.
            while let end = rest.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                take(rest[..<end])
                rest = Data(rest[(end + 1)...])
            }
        }
        if !rest.isEmpty { take(rest) }
        process.waitUntilExit()
        return Outcome(
            command: executable.lastPathComponent, status: process.terminationStatus, step: progress.step,
            message: progress.message.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
