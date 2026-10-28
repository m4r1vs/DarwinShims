import SwiftUI
import AppKit
import Darwin

@main
struct MenubarCompatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ignore SIGPIPE globally so writes to broken sockets return EPIPE rather than killing daemon
        signal(SIGPIPE, SIG_IGN)

        // App runs as accessory - completely hidden from Dock and Cmd+Tab switcher
        NSApp.setActivationPolicy(.accessory)

        // Load menubar items configuration and start polling/watching
        StatusBarManager.shared.start()

        // Start listening on UNIX domain socket /tmp/menubar-compat-$UID.sock
        DaemonServer.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        DaemonServer.shared.stop()
        StatusBarManager.shared.stop()
    }
}
