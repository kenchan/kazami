import Foundation
import Testing
@testable import WingCore

@Suite struct AttachViewTests {
    private let layoutJSON = #"""
    {"spaces":[
      {"id":"sp1","name":"wing","folder":"/x","machine":null,"active":true,"tabs":[{"id":"tb1","name":"1","active":true,"settled":false,"terminals":[{"terminal":"t15v","pane":"p1","status":"working","app":"claude-code","name":null,"sub_agents":[]}]}]},
      {"id":"sp2","name":"wing-agent","folder":"/h","machine":null,"active":false,"tabs":[
        {"id":"tb2","name":"old","active":false,"settled":false,"terminals":[]},
        {"id":"tb3","name":"1","active":true,"settled":false,"terminals":[{"terminal":"t170","pane":"p2","status":null,"app":null,"name":null,"sub_agents":[]}]}]}
    ],"recent":[]}
    """#

    @Test func findsExistingViewerSpaceByName() throws {
        let layout = try JSONDecoder().decode(HerdrLayout.self, from: Data(layoutJSON.utf8))
        let viewer = layout.viewer(spaceName: "wing-agent")
        #expect(viewer?.space == "sp2")
        #expect(viewer?.tab == "tb3")
        #expect(layout.viewer(spaceName: "missing") == nil)
    }

    @Test func herdrRequestRunsHcAttachInTheHome() throws {
        let json = AttachView.herdrSpaceRequest(spaceName: "wing-agent", folder: "/Users/k/wing", hcPath: "/Users/k/.local/bin/hc", terminal: "t162")
        let obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        #expect(obj?["name"] as? String == "wing-agent")
        #expect(obj?["folder"] as? String == "/Users/k/wing")
        #expect(obj?["argv"] as? [String] == ["/Users/k/.local/bin/hc", "attach", "t162"])
        #expect(obj?["focus"] as? Bool == true)
    }

    @Test func commandFileExecsAttach() {
        #expect(AttachView.commandFile(hcPath: "/b/hc", terminal: "t162") == "#!/bin/sh\nexec '/b/hc' attach 't162'\n")
    }
}
