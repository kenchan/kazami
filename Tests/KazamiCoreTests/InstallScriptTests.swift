import Foundation
import Testing

/// A clone of a small repository, a folder of installed apps, and stand-ins for GitHub and for the commands that touch the running app.
private final class Rig {
    let root: URL
    private(set) var output = ""
    var token = "secret"
    let today = "20260102"

    init(installed: String? = "old", running: Bool = true) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kazami-install-\(UUID().uuidString)")
        for dir in ["bin", "apps", "tmp"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/install-app").standardizedFileURL.path
        try stub("gh", """
            [ "$GH_TOKEN" = secret ] || exit 4
            echo "hint: use this instead of polling:" >&2
            case "$1 $2" in
            "pr view") for filter; do :; done; /usr/bin/jq -r "$filter" $d/pr-$3;;
            "pr ready") sed -i '' 's/"isDraft":true/"isDraft":false/' $d/pr-$3;;
            "api -X") n=${4##*/}; sed -i '' 's/"baseRefName":"[^"]*"/"baseRefName":"main"/' $d/pr-$n;;
            "pr merge")
              if [ -e $d/refusals ]; then rm $d/refusals; exit 1; fi
              grep -q '"isDraft":false' $d/pr-$3 && grep -q '"baseRefName":"main"' $d/pr-$3 && grep -q "\\"headRefOid\\":\\"$6\\"" $d/pr-$3 || exit 1
              cd $d/../github && git merge -q --no-ff -m "Merge #$3" $6 && git push -q origin main || exit 1
              sed -i '' 's/"OPEN"/"MERGED"/' $d/pr-$3
              [ ! -e $d/late-failure ] || sed -i '' 's/SUCCESS/FAILURE/' $d/pr-$(cat $d/late-failure);;
            esac
            """)
        try stub("git", "exec /usr/bin/git \"$@\"")
        try stub("pgrep", "[ ! -e $d/no-pgrep ] || exit 3\n[ -e $d/running ]")
        try stub("date", "echo 20260102")
        try stub("osascript", "[ ! -e $d/slow ] || exit 0\n[ -e $d/stuck ] || rm $d/running\n[ ! -e $d/no-reply ]")
        try stub("open", "[ ! -e $d/no-open ] || exit 1\nenv > $d/open-env; [ -e $d/crash ] || touch $d/running")
        try stub("codesign", "[ ! -e $d/unsigned ]")
        try stub("sleep", "[ ! -e $d/slow ] || rm $d/running $d/slow")
        try stub("mv", "for to; do :; done\nif grep -qxF \"$1\" $d/no-mv 2>/dev/null; then exit 1; fi\n/bin/mv \"$@\"")
        try sh("""
            git init -q --bare -b main origin.git
            git clone -q origin.git github 2>/dev/null
            cd github
            mkdir scripts && cp '\(script)' scripts/install-app
            echo build/ > .gitignore
            echo base > version
            printf 'test:\\n\\t@test ! -e broken && test -z "$$GH_TOKEN$$GITHUB_TOKEN"\\n\\t@test ! -e ../bin/dirty || touch extra.swift\\napp:\\n\\t@test -z "$$GH_TOKEN$$GITHUB_TOKEN"\\n\\trm -rf build && mkdir -p build/Kazami.app/Contents/MacOS && cp version build/Kazami.app/Contents/MacOS/Kazami\\n' > Makefile
            git add -A && git commit -q -m base && git push -q origin main
            cd .. && git clone -q origin.git repo
            """)
        if let installed { try app("Kazami.app", installed) }
        if running { try touch("running") }
    }

    func close() { try? FileManager.default.removeItem(at: root) }

    private func stub(_ name: String, _ body: String) throws {
        let file = root.appendingPathComponent("bin/\(name)")
        try "#!/bin/bash\nd=$(cd \"$(dirname \"$0\")\" && pwd)\necho \"\(name) $*\" >> $d/calls\n[ \"$(cat $d/signal 2>/dev/null)\" != \"\(name) $1\" ] || kill -TERM $PPID\n[ \"$(cat $d/lingers 2>/dev/null)\" != \(name) ] || { /bin/sleep 20 >/dev/null 2>&1 & }\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    func touch(_ name: String, _ text: String = "") throws {
        try text.write(to: root.appendingPathComponent("bin/\(name)"), atomically: true, encoding: .utf8)
    }

    @discardableResult
    func sh(_ command: String) throws -> String {
        let result = try run("/bin/bash", ["-ec", command], in: root)
        try #require(result.status == 0, "\(result.output)")
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Opens a pull request that writes the version to the file, and gives its head.
    func pullRequest(_ number: Int, version: String, file: String = "version", from: String = "main", base: String = "main", draft: Bool = true,
                     state: String = "OPEN", breaking: Bool = false, mergeable: String = "MERGEABLE", checks: [[String: String]] = []) throws -> String {
        let sha = try sh("""
            cd github && git checkout -q -b pr-\(number) \(from) && echo \(version) > \(file)
            \(breaking ? "touch broken" : "")
            git add -A && git commit -q -m \(version) && git push -q origin pr-\(number) && git rev-parse HEAD && git checkout -q main
            """)
        let pr: [String: Any] = ["state": state, "isDraft": draft, "headRefOid": sha, "headRefName": "pr-\(number)", "baseRefName": base,
                                 "mergeable": mergeable, "statusCheckRollup": checks]
        try JSONSerialization.data(withJSONObject: pr).write(to: root.appendingPathComponent("bin/pr-\(number)"))
        return sha
    }

    /// Merges a branch into another on GitHub, and gives the new head.
    func merge(_ branch: String, into target: String) throws -> String {
        try sh("""
            cd github && git checkout -q \(target) && { git merge -q --no-edit \(branch) >/dev/null || { git checkout -q --ours . && git add -A && git commit -q --no-edit; }; }
            git push -q origin \(target) && git rev-parse HEAD && git checkout -q main
            """)
    }

    var refs: String { get throws { try sh("git -C repo for-each-ref; git -C repo status --porcelain; git -C origin.git rev-parse main") } }

    /// Runs it dry and for real, and expects both to stop with nothing changed here or on GitHub.
    func expectNothingMerged(_ arguments: String..., reason: String, version: String = "old", sourceLocation: SourceLocation = #_sourceLocation) throws {
        let before = try refs
        try? FileManager.default.removeItem(at: root.appendingPathComponent("bin/calls"))
        for dry in [["--dry-run"], []] {
            #expect(try install(dry + arguments) == 1, "\(output)", sourceLocation: sourceLocation)
            try expectUntouched(reason, version: version, sourceLocation: sourceLocation)
            #expect(output.contains("Done so far: nothing."), "\(output)", sourceLocation: sourceLocation)
        }
        #expect(try refs == before, sourceLocation: sourceLocation)
        for change in ["pr ready", "pr merge", "gh api"] {
            #expect(!calls.contains(change), sourceLocation: sourceLocation)
        }
    }

    func app(_ name: String, _ version: String) throws {
        try sh("mkdir -p apps/\(name)/Contents/MacOS && echo \(version) > apps/\(name)/Contents/MacOS/Kazami")
    }

    @discardableResult
    func install(_ arguments: String...) throws -> Int32 { try install(arguments) }

    @discardableResult
    func install(_ arguments: [String]) throws -> Int32 {
        let result = try run(root.appendingPathComponent("repo/scripts/install-app").path, arguments, in: root)
        output = result.output
        return result.status
    }

    private func run(_ program: String, _ arguments: [String], in directory: URL) throws -> (status: Int32, output: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: program)
        p.arguments = arguments
        p.currentDirectoryURL = directory
        p.environment = ["PATH": root.appendingPathComponent("bin").path + ":/usr/bin:/bin:/usr/sbin:/sbin", "HOME": root.path, "TMPDIR": root.appendingPathComponent("tmp").path,
                         "KAZAMI_APP_DIR": root.appendingPathComponent("apps").path, "GH_TOKEN": token, "GITHUB_TOKEN": "other", "KAZAMI_HOME": "/home of kazami", "CLAUDE_CODE_SESSION_ID": "s1",
                         "GIT_AUTHOR_NAME": "a", "GIT_AUTHOR_EMAIL": "a@example.com", "GIT_COMMITTER_NAME": "a", "GIT_COMMITTER_EMAIL": "a@example.com"]
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// The apps in the folder and the version of each, such as "Kazami.app=old".
    var apps: [String] {
        get throws {
            try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("apps").path).sorted().map {
                let binary = root.appendingPathComponent("apps/\($0)/Contents/MacOS/Kazami")
                return "\($0)=\(((try? String(contentsOf: binary, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))"
            }
        }
    }

    var isRunning: Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent("bin/running").path) }
    var calls: String { (try? String(contentsOf: root.appendingPathComponent("bin/calls"), encoding: .utf8)) ?? "" }

    func expectUntouched(_ reason: String, version: String = "old", sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(output.contains("Stopped: ") && output.contains(reason), "\(output)", sourceLocation: sourceLocation)
        #expect(output.contains("The app was not touched."), "\(output)", sourceLocation: sourceLocation)
        #expect(try apps.first == "Kazami.app=\(version)", sourceLocation: sourceLocation)
        #expect(!calls.contains("osascript") && isRunning, sourceLocation: sourceLocation)
    }
}

@Suite struct InstallScriptTests {
    @Test func aReviewedDraftIsMergedBuiltAndInstalled() throws {
        let rig = try Rig()
        defer { rig.close() }
        let sha = try rig.pullRequest(9, version: "new")
        #expect(try rig.install("9@\(sha)") == 0, "\(rig.output)")
        #expect(try rig.apps == ["Kazami.app=new", "Kazami.app.\(rig.today)=old"])
        #expect(rig.isRunning)
        #expect(try rig.sh("git -C repo merge-base --is-ancestor \(sha) HEAD && git -C repo status --porcelain") == "")
        let environment = try String(contentsOf: rig.root.appendingPathComponent("bin/open-env"), encoding: .utf8)
        #expect(!environment.contains("_TOKEN") && environment.contains("KAZAMI_HOME=/home of kazami\n") && !environment.contains("CLAUDE_CODE"))
    }

    @Test func aStackIsMergedInOrder() throws {
        let rig = try Rig()
        defer { rig.close() }
        let first = try rig.pullRequest(17, version: "one")
        let second = try rig.pullRequest(18, version: "two", from: "pr-17", base: "pr-17")
        try rig.touch("refusals")
        #expect(try rig.install("18@\(second)", "17@\(first)") == 1)
        try rig.expectUntouched("#18 goes into pr-17")
        #expect(!rig.calls.contains("pr merge"))
        #expect(try rig.install("17@\(first)", "18@\(second)") == 0, "\(rig.output)")
        #expect(try rig.apps.first == "Kazami.app=two")
    }

    @Test func nothingIsMergedWhenTwoPullRequestsConflictWithEachOther() throws {
        let rig = try Rig()
        defer { rig.close() }
        let first = try rig.pullRequest(1, version: "one")
        let second = try rig.pullRequest(2, version: "two")
        try rig.expectNothingMerged("1@\(first)", "2@\(second)", reason: "#2 conflicts with main after #1: version. Install the ones before it first. Then merge main into its branch, push")
        #expect(try rig.install("1@\(first)") == 0, "\(rig.output)")
        try rig.expectNothingMerged("1@\(first)", "2@\(second)", reason: "#2 conflicts with main: version. Merge main into its branch, push", version: "one")
        let updated = try rig.merge("main", into: "pr-2")
        try rig.sh("sed -i '' 's/\(second)/\(updated)/' bin/pr-2")
        #expect(try rig.install("1@\(first)", "2@\(updated)") == 0, "\(rig.output)")
        #expect(try rig.apps.first == "Kazami.app=two")
    }

    @Test func pullRequestsThatFitTogetherAreMerged() throws {
        let rig = try Rig()
        defer { rig.close() }
        let first = try rig.pullRequest(1, version: "one")
        let second = try rig.pullRequest(2, version: "two", file: "notes")
        #expect(try rig.install("--dry-run", "1@\(first)", "2@\(second)") == 0, "\(rig.output)")
        #expect(try rig.install("1@\(first)", "2@\(second)") == 0, "\(rig.output)")
        #expect(try rig.apps.first == "Kazami.app=one" && rig.sh("cat repo/notes") == "two")
    }

    @Test func aPullRequestWithTwoMergeBasesIsNotMerged() throws {
        let rig = try Rig()
        defer { rig.close() }
        let first = try rig.pullRequest(1, version: "one")
        try rig.sh("cd github && echo later > later && git add -A && git commit -q -m later && git push -q origin main && git branch both pr-1")
        _ = try rig.merge("main", into: "both")
        let second = try rig.pullRequest(2, version: "two", file: "notes", from: "both")
        try rig.expectNothingMerged("1@\(first)", "2@\(second)", reason: "#2 has 2 merge bases with main after #1")
        #expect(try rig.install("1@\(first)") == 0, "\(rig.output)")
        try rig.expectNothingMerged("2@\(second)", reason: "#2 has 2 merge bases with main, ", version: "one")
        let updated = try rig.merge("main", into: "pr-2")
        try rig.sh("sed -i '' 's/\(second)/\(updated)/' bin/pr-2")
        #expect(try rig.install("2@\(updated)") == 0, "\(rig.output)")
    }

    @Test func theFilesAreNamedWhenGitHubSeesTheConflictToo() throws {
        let rig = try Rig()
        defer { rig.close() }
        let sha = try rig.pullRequest(1, version: "one", mergeable: "CONFLICTING")
        try rig.expectNothingMerged("1@\(sha)", reason: "GitHub says that #1 conflicts with main. Merge main into its branch, push")
        try rig.sh("cd github && echo other > version && git add -A && git commit -q -m other && git push -q origin main")
        try rig.expectNothingMerged("1@\(sha)", reason: "#1 conflicts with main: version.")
    }

    @Test func withoutAPullRequestMainIsInstalled() throws {
        let rig = try Rig(installed: nil, running: false)
        defer { rig.close() }
        #expect(try rig.install() == 0, "\(rig.output)")
        #expect(try rig.apps == ["Kazami.app=base"])
        #expect(!rig.calls.contains("gh ") && !rig.calls.contains("osascript"))
    }

    @Test func aRunThatStoppedGoesOnWithTheSameArguments() throws {
        let rig = try Rig()
        defer { rig.close() }
        let sha = try rig.pullRequest(9, version: "new")
        try rig.touch("unsigned")
        #expect(try rig.install("9@\(sha)") == 1)
        try rig.expectUntouched("signature")
        #expect(rig.output.contains("Done so far: marked #9 ready, merged #9, updated main to "))
        try rig.sh("rm bin/unsigned; echo stale > apps/Kazami.app.new/stale")
        #expect(try rig.install("9@\(sha)") == 0, "\(rig.output)")
        #expect(rig.output.contains("#9 is already merged"))
        #expect(try rig.apps.count == 2)
        #expect(try rig.sh("ls apps/Kazami.app") == "Contents")
    }

    @Test func nothingIsMergedWhenAPullRequestIsNotAsReviewed() throws {
        let rig = try Rig()
        defer { rig.close() }
        let good = try rig.pullRequest(1, version: "good")
        let sha = try rig.pullRequest(2, version: "bad", checks: [["__typename": "CheckRun", "status": "COMPLETED", "conclusion": "FAILURE"]])
        #expect(try rig.install("1@\(good)", "2@\(good)") == 1)
        try rig.expectUntouched("the head of #2 is \(sha), not the given \(good)")
        #expect(try rig.install("1@\(good)", "2@\(sha)") == 1)
        try rig.expectUntouched("failed checks of #2: 1")
        let slow = try rig.pullRequest(3, version: "slow", checks: [["__typename": "CheckRun", "status": "IN_PROGRESS", "conclusion": ""],
                                                                 ["__typename": "StatusContext", "state": "SUCCESS"]])
        #expect(try rig.install("3@\(slow)") == 1)
        try rig.expectUntouched("unfinished checks of #3: 1")
        let closed = try rig.pullRequest(4, version: "closed", state: "CLOSED")
        #expect(try rig.install("4@\(closed)") == 1)
        try rig.expectUntouched("#4 is CLOSED")
        let conflicting = try rig.pullRequest(5, version: "conflicting", mergeable: "CONFLICTING")
        #expect(try rig.install("5@\(conflicting)") == 1)
        try rig.expectUntouched("#5 conflicts with main")
        #expect(try rig.install("1@\(good.prefix(7))") == 2)
        rig.token = ""
        #expect(try rig.install("1@\(good)") == 2)
        #expect(!rig.calls.contains("pr merge") && !rig.calls.contains("pr ready"))
    }

    @Test func changesInMainStopItBeforeTheMerge() throws {
        let rig = try Rig()
        defer { rig.close() }
        let sha = try rig.pullRequest(9, version: "new")
        try rig.sh("touch repo/extra.swift")
        #expect(try rig.install("9@\(sha)") == 1)
        try rig.expectUntouched("main has local changes: ?? extra.swift")
        try rig.sh("cd repo && git add -A && git commit -q -m local")
        #expect(try rig.install("9@\(sha)") == 1)
        try rig.expectUntouched("not on origin/main")
        try rig.sh("cd repo && git checkout -q -b other")
        #expect(try rig.install("9@\(sha)") == 1)
        try rig.expectUntouched("is not on main")
        #expect(!rig.calls.contains("gh "))
    }

    @Test func aFailedTestLeavesTheAppAlone() throws {
        let rig = try Rig()
        defer { rig.close() }
        let sha = try rig.pullRequest(9, version: "new", breaking: true)
        #expect(try rig.install("9@\(sha)") == 1)
        try rig.expectUntouched("make test failed")
        #expect(try rig.apps == ["Kazami.app=old"])
    }

    @Test func anAppThatDoesNotQuitIsNotReplaced() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.touch("stuck")
        #expect(try rig.install() == 1)
        #expect(rig.output.contains("did not quit"))
        #expect(rig.output.contains("still runs"))
        #expect(try rig.apps == ["Kazami.app=old", "Kazami.app.new=base"])
        try rig.sh("rm bin/stuck")
        try rig.touch("no-reply")
        #expect(try rig.install() == 1)
        #expect(rig.output.contains("It was opened again.") && rig.isRunning)
        #expect(try rig.apps == ["Kazami.app=old", "Kazami.app.new=base"])
        try rig.touch("no-pgrep")
        #expect(try rig.install() == 1)
        #expect(rig.output.contains("cannot tell whether Kazami runs"))
        #expect(try rig.apps == ["Kazami.app=old", "Kazami.app.new=base"])
    }

    @Test func aSignalLeavesAWholeAppRunning() throws {
        for (command, version) in [("codesign --verify", "old"), ("osascript -e", "old"), ("mv ROOT/apps/Kazami.app", "base"), ("open ROOT/apps/Kazami.app", "base")] {
            let rig = try Rig()
            defer { rig.close() }
            try rig.touch("signal", command.replacingOccurrences(of: "ROOT", with: rig.root.path))
            let status = try rig.install()
            #expect(try rig.apps.first == "Kazami.app=\(version)", "\(command)")
            #expect(rig.isRunning, "\(command)")
            if version == "base" {
                #expect(status == 0, "\(rig.output)")
            } else {
                #expect(status == 1 && rig.output.contains("Stopped: interrupted"), "\(command): \(rig.output)")
            }
        }
    }

    @Test func aKazamiThatQuitsAfterTheSignalIsOpenedAgain() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.touch("signal", "osascript -e")
        try rig.touch("slow")
        #expect(try rig.install() == 1)
        #expect(rig.output.contains("Stopped: interrupted") && rig.output.contains("It was opened again."), "\(rig.output)")
        #expect(try rig.isRunning && rig.apps.first == "Kazami.app=old")
    }

    @Test func aSignalWhileTheNewVersionStartsIsReported() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.touch("crash")
        try rig.touch("signal", "sleep 0.5")
        #expect(try rig.install() == 1)
        #expect(rig.output.contains("Stopped: interrupted") && rig.output.contains("The new version is installed"), "\(rig.output)")
        #expect(try rig.apps == ["Kazami.app=base", "Kazami.app.\(rig.today)=old"])
    }

    @Test func aFailureAfterTheSwapSaysThatTheNewVersionIsInstalled() throws {
        for (failure, reason) in [("no-open", "cannot open"), ("crash", "is not running")] {
            let rig = try Rig()
            defer { rig.close() }
            try rig.touch(failure)
            #expect(try rig.install() == 1)
            #expect(rig.output.contains(reason) && rig.output.contains("The new version is installed; the one before is"), "\(rig.output)")
            #expect(try rig.apps == ["Kazami.app=base", "Kazami.app.\(rig.today)=old"])
        }
    }

    @Test func theKeptVersionIsNamedWhenNothingCanBeMovedBack() throws {
        let rig = try Rig()
        defer { rig.close() }
        let app = rig.root.appendingPathComponent("apps/Kazami.app").path
        try rig.touch("no-mv", "\(app).new\n\(app).\(rig.today)\n")
        #expect(try rig.install() == 1)
        #expect(rig.output.contains("Kazami.app is missing; the version before is \(app).\(rig.today)."))
        try rig.sh("rm bin/no-mv")
        #expect(try rig.install("--rollback") == 0, "\(rig.output)")
        #expect(try rig.apps.first == "Kazami.app=old")
        #expect(rig.isRunning)
    }

    @Test func mainMustHoldWhatWasReviewedAndNothingElse() throws {
        let rig = try Rig()
        defer { rig.close() }
        let squashed = try rig.pullRequest(9, version: "new", state: "MERGED")
        #expect(try rig.install("9@\(squashed)") == 1)
        try rig.expectUntouched("main does not contain \(squashed)")
        try rig.touch("dirty")
        #expect(try rig.install() == 1)
        try rig.expectUntouched("main has local changes: ?? extra.swift")
    }

    @Test(arguments: ["Kazami.app", "Kazami.app.new"])
    func aFailedMovePutsTheOldVersionBack(_ name: String) throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.touch("no-mv", rig.root.appendingPathComponent("apps/\(name)").path)
        #expect(try rig.install() == 1)
        #expect(rig.output.contains("Stopped: cannot move"))
        #expect(try rig.apps == ["Kazami.app=old", "Kazami.app.new=base"])
        #expect(rig.isRunning)
    }

    @Test func keptVersionsSortByAgeAndTheNewestComesBack() throws {
        let rig = try Rig()
        defer { rig.close() }
        let today = rig.today
        try rig.app("Kazami.app.old", "older")
        try rig.app("Kazami.app.9-notes", "notes")
        #expect(try rig.install("--rollback") == 1)
        try rig.expectUntouched("no kept version")
        try rig.app("Kazami.app.20200101", "ancient")
        try rig.app("Kazami.app.\(today)c", "previous")
        #expect(try rig.install("--rollback") == 0, "\(rig.output)")
        #expect(try rig.apps == ["Kazami.app=previous", "Kazami.app.20200101=ancient", "Kazami.app.\(today)c=previous", "Kazami.app.\(today)d=old", "Kazami.app.9-notes=notes", "Kazami.app.old=older"])
        #expect(try rig.install("--rollback") == 0, "\(rig.output)")
        #expect(try rig.apps.first == "Kazami.app=old")
        #expect(!rig.calls.contains("gh "))
    }

    @Test func aDryRunChangesNothing() throws {
        let rig = try Rig()
        defer { rig.close() }
        let sha = try rig.pullRequest(9, version: "new")
        try rig.app("Kazami.app.20200101", "ancient")
        let before = try rig.sh("git -C repo rev-parse HEAD; git -C origin.git rev-parse main")
        #expect(try rig.install("--dry-run", "9@\(sha)") == 0, "\(rig.output)")
        #expect(rig.output.contains("Would merge #9 at \(sha)"))
        #expect(try rig.output.contains("Kazami.app.\(rig.today)\n"))
        #expect(try rig.install("--dry-run", "--rollback") == 0)
        #expect(rig.output.contains("Kazami.app.20200101"))
        #expect(try rig.apps == ["Kazami.app=old", "Kazami.app.20200101=ancient"])
        #expect(try rig.sh("git -C repo rev-parse HEAD; git -C origin.git rev-parse main") == before)
        #expect(!rig.calls.contains("pr merge") && !rig.calls.contains("pr ready") && !rig.calls.contains("osascript") && !rig.calls.contains("open "))
        #expect(try rig.install("--dry-run", "9@\(before.prefix(40))") == 1)
    }

    @Test func aSecondRunDoesNotStartBesideTheFirst() throws {
        let rig = try Rig()
        defer { rig.close() }
        try rig.sh("exec 9<apps; lockf -s -t 0 9; /bin/sleep 30 >/dev/null 2>&1 & echo $! > holder")
        #expect(try rig.install() == 1)
        try rig.expectUntouched("another run is going on")
        #expect(try rig.install("--rollback") == 1)
        #expect(try rig.install("--dry-run") == 0)
        try rig.sh("kill -9 $(cat holder); while kill -0 $(cat holder) 2>/dev/null; do /bin/sleep 0.1; done")
        #expect(try rig.install() == 0, "\(rig.output)")
        #expect(try rig.apps == ["Kazami.app=base", "Kazami.app.\(rig.today)=old"])
    }

    @Test func whatGitAndTheAppLeaveRunningDoesNotHoldTheLock() throws {
        for lingering in ["git", "gh", "osascript", "open"] {
            let rig = try Rig()
            defer { rig.close() }
            let sha = try rig.pullRequest(9, version: "new")
            try rig.touch("lingers", lingering)
            #expect(try rig.install("9@\(sha)") == 0, "\(lingering): \(rig.output)")
            #expect(try rig.install("--rollback") == 0, "\(lingering): \(rig.output)")
        }
    }

    @Test func checksAreReadAgainBeforeEachMerge() throws {
        let rig = try Rig()
        defer { rig.close() }
        let first = try rig.pullRequest(1, version: "one")
        let second = try rig.pullRequest(2, version: "two", from: "pr-1", checks: [["__typename": "StatusContext", "state": "SUCCESS"]])
        try rig.touch("late-failure", "2")
        #expect(try rig.install("1@\(first)", "2@\(second)") == 1)
        try rig.expectUntouched("failed checks of #2: 1")
        #expect(rig.output.contains("Done so far: marked #1 ready, merged #1."))
    }
}
