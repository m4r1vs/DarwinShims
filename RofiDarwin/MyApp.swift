import SwiftUI
import AppKit
import Darwin

@main
struct MyApp: App {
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

        // Register bundled Reforma 2018 fonts into CoreText process cache
        Typography.registerBundledFonts()

        // App runs as accessory - completely hidden from Dock and Cmd+Tab switcher
        NSApp.setActivationPolicy(.accessory)

        // Pre-warm the borderless picker panel in memory for instant presentation (<15ms)
        Task { @MainActor in
            _ = SessionManager.shared
        }

        // Start listening on UNIX domain socket /tmp/rofi-$UID.sock
        DaemonServer.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        DaemonServer.shared.stop()
    }
}
