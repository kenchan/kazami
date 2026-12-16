import AppKit
import SwiftUI
import WingCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var statusItem: StatusItemController?
    private var floating: FloatingCharacterController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        model.start()
        statusItem = StatusItemController(model: model)
        floating = FloatingCharacterController(model: model)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { model.showMainWindow() }
        return true
    }
}

struct WingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window("wing", id: "main") {
            RootView()
                .environmentObject(delegate.model)
                .frame(minWidth: 380, minHeight: 480)
        }
        .defaultSize(width: 460, height: 720)
    }
}

WingApp.main()
