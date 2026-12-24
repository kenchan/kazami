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
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-l", "-i", "-c", "/bin/sh -c 'echo; echo \"\(mark)$PATH\"'"]
        process.environment = environment
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        guard (try? process.run()) != nil else { return nil }
        if ended.wait(timeout: .now() + timeout) == .timedOut {
            // Why SIGKILL: an interactive shell ignores SIGTERM. What it waits for would live on without it.
            for pid in SessionLocator.descendants(of: Int(process.processIdentifier), in: SessionLocator.processTable()) { kill(pid_t(pid), SIGKILL) }
        }
        return parse((try? Data(contentsOf: answer)).map { String(decoding: $0, as: UTF8.self) } ?? "")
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
