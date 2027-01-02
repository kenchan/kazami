import Foundation
import Testing
@testable import KazamiCore

@Suite struct HCScreenTests {
    private func hc(_ script: String, limit: TimeInterval = 600, _ check: (HCClient, URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hc-screen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hc = folder.appendingPathComponent("hc")
        try "#!/bin/sh\n\(script)\n".write(to: hc, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hc.path)
        try await check(HCClient(hcPath: hc.path, herdrAppPath: nil, readLimit: limit), folder)
    }

    @Test func aReadInTimeGivesTheScreen() async throws {
        try await hc("echo \"$@\"") { client, _ in
            let screen = try await client.screen("t1")
            #expect(screen == "read --lines 0 t1\n")
        }
    }

    /// The way the app goes: the runtime, hc, the watch and the words on the screen.
    @Test func theAppSaysThatClaudeCannotBeReached() async throws {
        let line = "✻ Can't reach the API server — check your internet or DNS (ENOTFOUND) · retrying in 3m 30s · attempt 13/22"
        try await hc("[ \"$*\" = 'read --lines 0 t1' ] && printf '%s\\n' \"\(line)\" '' '────' '❯ ' '────'") { client, folder in
            let runtime: any AgentRuntime = HCClaudeRuntime(home: AgentHome(url: folder), terminalName: "a", hc: client)
            var watch = RetryWatch()
            let read = watch.start(working: true, now: Date())
            let screen = try await runtime.screen("t1")
            watch.finish(try #require(read), screen: screen)
            let retry = try #require(watch.retry)
            #expect(retry.title == "Can’t reach Claude")
            #expect(retry.message == "Can’t reach Claude. Trying again automatically (13/22)")
        }
    }

    @Test func aReadOverItsLimitIsEndedAndFails() async throws {
        try await hc(#"trap '' TERM; echo $$ > "$(dirname "$0")/pid"; exec sleep 600"#, limit: 3) { client, folder in
            let begun = Date()
            await #expect(throws: HCError.self) { try await client.screen("t1") }
            let took = Date().timeIntervalSince(begun)
            #expect(took >= 3 && took < 300)
            let written = try String(contentsOf: folder.appendingPathComponent("pid"), encoding: .utf8)
            let pid = try #require(pid_t(written.trimmingCharacters(in: .whitespacesAndNewlines)))
            for _ in 0..<100 where kill(pid, 0) == 0 { try await Task.sleep(nanoseconds: 100_000_000) }
            #expect(kill(pid, 0) == -1 && errno == ESRCH)
        }
    }

    @Test func aReadOverItsLimitFailsThoughAnotherProgramKeepsItsOutputOpen() async throws {
        try await hc(#"sleep 240 & echo $! > "$(dirname "$0")/pid"; wait"#, limit: 3) { client, folder in
            let begun = Date()
            await #expect(throws: HCError.self) { try await client.screen("t1") }
            #expect(Date().timeIntervalSince(begun) < 200)
            let written = try String(contentsOf: folder.appendingPathComponent("pid"), encoding: .utf8)
            kill(try #require(pid_t(written.trimmingCharacters(in: .whitespacesAndNewlines))), SIGKILL)
        }
    }
}
