import AppKit
import SwiftUI
import UserNotifications
import KazamiCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var statusItem: StatusItemController?
    private var floating: FloatingCharacterController?
    private var heartbeat: HeartbeatScheduler?
    private var notificationOpener: NotificationOpener?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        model.start()
        model.voice = VoiceInput(model: model)
        statusItem = StatusItemController(model: model)
        floating = FloatingCharacterController(model: model)
        heartbeat = HeartbeatScheduler(model: model, client: try? HCClient.locate())
        let opener = NotificationOpener { [weak model] in model?.showMainWindow() }
        notificationOpener = opener
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = opener
            Notifier.requestPermission()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.session?.attention = false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { model.showMainWindow() }
        return true
    }
}

struct KazamiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window(Text(verbatim: "Kazami"), id: "main") {
            RootView()
                .environmentObject(delegate.model)
                .frame(minWidth: 380, minHeight: 480)
        }
        .defaultSize(width: 460, height: 720)
    }
}

KazamiApp.main()
