import Foundation

/// The PATH an agent is started with. hc looks for a program on the PATH hc itself was started
/// with and does not pass on its caller's, and that one can lack the folder `claude` is in.
public enum LaunchPath {
    static let mark = "KAZAMI_PATH="

    static func usualFolders(home: String) -> [String] {
        ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
    }

    /// The first PATH that is known, with the usual folders after it.
    static func path(shell: String?, own: String?, home: String) -> String {
        let known = [shell, own].compactMap { $0 }.first { !$0.isEmpty } ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let folders = known.split(separator: ":").map(String.init)
        return (folders + usualFolders(home: home).filter { !folders.contains($0) }).joined(separator: ":")
    }

    /// Whether `program` can be started with that PATH. One given with a folder is left to hc.
    static func finds(_ program: String, on path: String) -> Bool {
        program.contains("/") || path.split(separator: ":").contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(program)") }
    }

    static func command(_ command: [String], path: String) -> [String] {
        ["/usr/bin/env", "PATH=\(path)"] + command
    }

    /// What the user's own shell has as PATH, or nil when it does not say within `timeout` seconds.
    // Why an interactive shell: many people set PATH in .zshrc, which a login shell alone does not read.
    // Why sh inside it: this line means the same in zsh, bash and fish, and fish prints a PATH of its own form.
    static func ofShell(_ shell: String, in folder: URL, environment: [String: String] = HCClient.childEnvironment, timeout: TimeInterval = 10) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: ask(shell, in: folder, environment: environment, timeout: timeout)) }
        }
    }

    // Why a file and not a pipe: something the profile leaves running keeps a pipe open, and reading it would never end.
    private static func ask(_ shell: String, in folder: URL, environment: [String: String], timeout: TimeInterval) -> String? {
        let answer = FileManager.default.temporaryDirectory.appendingPathComponent("kazami-path-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: answer.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let output = try? FileHandle(forWritingTo: answer) else { return nil }
        defer {
            try? output.close()
            try? FileManager.default.removeItem(at: answer)
        }
        guard let pid = startWithoutTerminal([shell, "-l", "-i", "-c", "/bin/sh -c 'echo; echo \"\(mark)$PATH\"'"],
                                             in: folder, environment: environment, output: output.fileDescriptor) else { return nil }
        let end = DispatchTime.now() + timeout
        while waitpid(pid, nil, WNOHANG) == 0 {
            if DispatchTime.now() >= end {
                // Why SIGKILL: an interactive shell ignores SIGTERM. What it waits for would live on without it.
                for child in SessionLocator.descendants(of: Int(pid), in: SessionLocator.processTable()) { kill(pid_t(child), SIGKILL) }
                DispatchQueue.global().async { waitpid(pid, nil, 0) }
                break
            }
            usleep(20_000)
        }
        return parse((try? Data(contentsOf: answer)).map { String(decoding: $0, as: UTF8.self) } ?? "")
    }

    /// Starts a program in a session of its own, so that it has no terminal even when Kazami has one.
    // Why not Process: it only makes a process group. An interactive zsh then asks for the terminal of
    // its parent, and is stopped because it is in the background there.
    private static func startWithoutTerminal(_ command: [String], in folder: URL, environment: [String: String], output: Int32) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addchdir_np(&actions, folder.path)
        var blocked = sigset_t(), defaults = sigset_t()
        sigemptyset(&blocked)
        sigfillset(&defaults)
        posix_spawnattr_setsigmask(&attributes, &blocked)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

        let argv = command.map { strdup($0) } + [nil], env = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + env).forEach { free($0) } }
        var pid: pid_t = 0
        return posix_spawn(&pid, command[0], &actions, &attributes, argv, env) == 0 ? pid : nil
    }

    static func parse(_ output: String) -> String? {
        output.split(whereSeparator: \.isNewline).last { $0.hasPrefix(mark + "/") }.map { String($0.dropFirst(mark.count)) }
    }

    static var loginShell: String {
        if let shell = ProcessInfo.processInfo.environment["SHELL"], shell.hasPrefix("/") { return shell }
        guard let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell else { return "/bin/zsh" }
        return String(cString: shell)
    }

    /// Asks the user's shell, and goes on without it when it does not answer.
    public static func current(folder: URL) async -> String {
        path(shell: await ofShell(loginShell, in: folder), own: ProcessInfo.processInfo.environment["PATH"],
             home: FileManager.default.homeDirectoryForCurrentUser.path)
    }
}
