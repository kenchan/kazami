import Foundation
import Testing
@testable import KazamiCore

@Suite struct HCScreenTests {
    private func hc(_ script: String, _ check: (HCClient, URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hc-screen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hc = folder.appendingPathComponent("hc")
        try "#!/bin/sh\n\(script)\n".write(to: hc, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hc.path)
        try await check(HCClient(hcPath: hc.path, herdrAppPath: nil), folder)
    }

    @Test func aReadInTimeGivesTheScreen() async throws {
        try await hc("echo \"$@\"") { client, _ in
            let screen = try await client.screen("t1", limit: 600)
            #expect(screen == "read --lines 0 t1\n")
        }
    }

    @Test func theAppReadsTheScreenWithHC() async throws {
        try await hc(#"echo "$@" > "$(dirname "$0")/asked""#) { client, folder in
            let commands: any HCCommands = client
            // Why not look at what comes back: with all tests at once it can take longer than the app waits.
            _ = try? await commands.screen("t1")
            let asked = try String(contentsOf: folder.appendingPathComponent("asked"), encoding: .utf8)
            #expect(asked == "read --lines 0 t1\n")
        }
    }

    @Test func aReadOverItsLimitIsEndedAndFails() async throws {
        try await hc(#"trap '' TERM; echo $$ > "$(dirname "$0")/pid"; exec sleep 600"#) { client, folder in
            let begun = Date()
            await #expect(throws: HCError.self) { try await client.screen("t1", limit: 3) }
            let took = Date().timeIntervalSince(begun)
            #expect(took >= 3 && took < 300)
            let written = try String(contentsOf: folder.appendingPathComponent("pid"), encoding: .utf8)
            let pid = try #require(pid_t(written.trimmingCharacters(in: .whitespacesAndNewlines)))
            for _ in 0..<100 where kill(pid, 0) == 0 { try await Task.sleep(nanoseconds: 100_000_000) }
            #expect(kill(pid, 0) == -1 && errno == ESRCH)
        }
    }

    @Test func aReadOverItsLimitFailsThoughAnotherProgramKeepsItsOutputOpen() async throws {
        try await hc(#"sleep 240 & echo $! > "$(dirname "$0")/pid"; wait"#) { client, folder in
            let begun = Date()
            await #expect(throws: HCError.self) { try await client.screen("t1", limit: 3) }
            #expect(Date().timeIntervalSince(begun) < 200)
            let written = try String(contentsOf: folder.appendingPathComponent("pid"), encoding: .utf8)
            kill(try #require(pid_t(written.trimmingCharacters(in: .whitespacesAndNewlines))), SIGKILL)
        }
    }
}
