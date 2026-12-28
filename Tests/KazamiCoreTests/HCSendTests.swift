import Foundation
import Testing
@testable import KazamiCore

@Suite struct HCSendTests {
    /// Reads its arguments as hc does: a word that starts with "-" is an option, wherever it is, until a "--".
    private static let hc = #"""
    #!/bin/sh
    here=$(dirname "$0")
    [ "$1" = send ] || exit 2
    shift
    options=yes
    n=0
    for word; do
        if [ $options = yes ]; then
            case $word in
                --) options=no; continue;;
                --json) continue;;
                -*) echo "unexpected argument '$word'" >&2; exit 2;;
            esac
        fi
        n=$((n + 1))
        printf %s "$word" > "$here/word$n"
    done
    [ $n = 2 ] || { echo "$n words" >&2; exit 2; }
    """#

    @Test(arguments: ["- 牛乳を買う", "-", "--", "--force", "--json", "--force も付けて", "- 1つ目\n- 2つ目\n\n終わり", "ふつうの文"])
    func aTextArrivesAsItIsWhateverItStartsWith(text: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hc-send-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hc = folder.appendingPathComponent("hc")
        try Self.hc.write(to: hc, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hc.path)

        try await HCClient(hcPath: hc.path, herdrAppPath: nil).send("t1", text: text)
        #expect(try String(contentsOf: folder.appendingPathComponent("word1"), encoding: .utf8) == "t1")
        #expect(try String(contentsOf: folder.appendingPathComponent("word2"), encoding: .utf8) == text)
    }
}
