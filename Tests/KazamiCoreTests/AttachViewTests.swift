import Foundation
import Testing
@testable import KazamiCore

@Suite struct AttachViewTests {
    private let layoutJSON = #"""
    {"spaces":[
      {"id":"sp1","name":"kazami","folder":"/x","machine":null,"active":true,"tabs":[{"id":"tb1","name":"1","active":true,"settled":false,"terminals":[{"terminal":"t15v","pane":"p1","status":"working","app":"claude-code","name":null,"sub_agents":[]}]}]},
      {"id":"sp2","name":"kazami-agent","folder":"/h","machine":null,"active":false,"tabs":[
        {"id":"tb2","name":"old","active":false,"settled":false,"terminals":[]},
        {"id":"tb3","name":"1","active":true,"settled":false,"terminals":[{"terminal":"t170","pane":"p2","status":null,"app":null,"name":null,"sub_agents":[]}]}]}
    ],"recent":[]}
    """#

    @Test func findsExistingViewerSpaceByName() throws {
        let layout = try JSONDecoder().decode(HerdrLayout.self, from: Data(layoutJSON.utf8))
        let viewer = layout.viewer(spaceName: "kazami-agent")
        #expect(viewer?.space == "sp2")
        #expect(viewer?.tab == "tb3")
        #expect(layout.viewer(spaceName: "missing") == nil)
    }

    @Test func herdrRequestRunsHcAttachInTheHome() throws {
        let json = AttachView.herdrSpaceRequest(spaceName: "kazami-agent", folder: "/Users/k/kazami", hcPath: "/Users/k/.local/bin/hc", terminal: "t162")
        let obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        #expect(obj?["name"] as? String == "kazami-agent")
        #expect(obj?["folder"] as? String == "/Users/k/kazami")
        #expect(obj?["argv"] as? [String] == ["/Users/k/.local/bin/hc", "attach", "t162"])
        #expect(obj?["focus"] as? Bool == true)
    }

    @Test func commandFileExecsAttach() {
        #expect(AttachView.commandFile(hcPath: "/b/hc", terminal: "t162") == "#!/bin/sh\nexec '/b/hc' attach 't162'\n")
    }

    @Test func commandFileKeepsAQuoteInsideTheWord() {
        #expect(AttachView.commandFile(hcPath: "/b/it's/hc", terminal: "x'$(id)'") == #"""
        #!/bin/sh
        exec '/b/it'\''s/hc' attach 'x'\''$(id)'\'''

        """#)
    }
}

@Suite struct HerdrAdoptTests {
    private let layoutJSON = #"""
    {"spaces":[
      {"id":"sp2","name":"kazami-agent","tabs":[{"id":"tb3","terminals":[
        {"terminal":"t165","pane":"p2","status":"done"},
        {"terminal":"t162","pane":"adopt:p:t162","status":"idle","sub_agents":["t17v"]}]}]}
    ]}
    """#

    @Test func findsWhereATerminalIsShown() throws {
        let layout = try JSONDecoder().decode(HerdrLayout.self, from: Data(layoutJSON.utf8))
        #expect(layout.place(of: "t162")?.space == "sp2")
        #expect(layout.place(of: "t162")?.tab == "tb3")
        #expect(layout.place(of: "t17v") == nil)
        #expect(layout.terminals(inTab: "tb3").map(\.pane) == ["p2", "adopt:p:t162"])
        #expect(layout.terminals(inTab: "missing").isEmpty)
    }

    @Test func labelsLetHerdrGiveTheAgentATabOfItsOwn() {
        #expect(HerdrAdopt.labelArguments(terminal: "t162", space: "sp2") == ["label", "t162", "herdr.space=sp2"])
    }

    @Test func theAgentTabIsNamedAfterTheAgent() throws {
        let obj = try JSONSerialization.jsonObject(with: Data(HerdrAdopt.renameTabRequest(tab: "adopt:tb:t1c9", name: "kazami-agent").utf8)) as? [String: String]
        #expect(obj == ["id": "adopt:tb:t1c9", "name": "kazami-agent"])
    }

    @Test func newSpaceRequestHasNoProgram() throws {
        let obj = try JSONSerialization.jsonObject(with: Data(HerdrAdopt.spaceRequest(name: "kazami-agent", folder: "/h/kazami", focus: false).utf8)) as? [String: Any]
        #expect(obj?["name"] as? String == "kazami-agent")
        #expect(obj?["folder"] as? String == "/h/kazami")
        #expect(obj?["focus"] as? Bool == false)
        #expect(obj?["argv"] == nil)
    }

    @Test func theRememberedSpaceWinsWhileItExists() throws {
        let layout = try JSONDecoder().decode(HerdrLayout.self, from: Data(#"{"spaces":[{"id":"sp1","name":"kazami-agent","tabs":[]},{"id":"sp2","name":"renamed","tabs":[]}]}"#.utf8))
        #expect(layout.space(remembered: "sp2", name: "kazami-agent") == "sp2")
        #expect(layout.space(remembered: "gone", name: "kazami-agent") == "sp1")
        #expect(layout.space(remembered: nil, name: "kazami-agent") == "sp1")
        #expect(layout.space(remembered: "gone", name: "missing") == nil)
    }

    @Test func listsEveryTerminalInASpace() throws {
        let layout = try JSONDecoder().decode(HerdrLayout.self, from: Data(layoutJSON.utf8))
        #expect(layout.terminals(inSpace: "sp2").map(\.terminal) == ["t165", "t162"])
        #expect(layout.terminals(inSpace: "missing").isEmpty)
    }

    @Test func recognisesAViewerEvenWhenAShellWrapsIt() {
        let fish = ["/run/current-system/sw/bin/fish", "-lic", "command $argv[2..]; exec $argv[1] -li", "/run/current-system/sw/bin/fish", "/Users/k/.local/bin/hc", "attach", "t162"]
        #expect(HerdrAdopt.isViewer(argv: fish, of: "t162"))
        #expect(HerdrAdopt.isViewer(argv: ["/b/hc", "attach", "t162"], of: "t162"))
        #expect(!HerdrAdopt.isViewer(argv: ["/b/hc", "attach", "t1620"], of: "t162"))
        #expect(!HerdrAdopt.isViewer(argv: ["claude", "--resume", "x"], of: "t162"))
    }
}

@Suite struct AgentRecoveryTests {
    private func detail(_ json: String) throws -> TerminalDetail {
        try JSONDecoder().decode(TerminalDetail.self, from: Data(json.utf8))
    }

    @Test func aClosedHerdrPaneIsRecovered() throws {
        let closed = try detail(#"{"address":"t162","state":"finished","reason":"killed","labels":{"herdr.space":"sp2","herdr.tab":"tb3"},"argv":["claude"]}"#)
        #expect(AgentRecovery.wasClosedInHerdr(closed))
    }

    @Test func otherEndingsStayFinal() throws {
        #expect(!AgentRecovery.wasClosedInHerdr(try detail(#"{"address":"t162","state":"finished","reason":"killed","labels":{"kazami.home":"/h"}}"#)))
        #expect(!AgentRecovery.wasClosedInHerdr(try detail(#"{"address":"t162","state":"finished","reason":"exited","labels":{"herdr.space":"sp2"}}"#)))
        #expect(!AgentRecovery.wasClosedInHerdr(try detail(#"{"address":"t162","state":"live","labels":{"herdr.space":"sp2"}}"#)))
        #expect(!AgentRecovery.wasClosedInHerdr(try detail(#"{"address":"t162","state":"finished"}"#)))
    }

    @Test func restartsAreCappedWithinTenMinutes() {
        var recovery = AgentRecovery()
        let start = Date(timeIntervalSince1970: 0)
        let answers = [0, 60, 120, 180, 601].map { recovery.allow(at: start.addingTimeInterval(TimeInterval($0))) }
        #expect(answers == [true, true, true, false, true])
    }
}
