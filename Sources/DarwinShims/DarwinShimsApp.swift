import AppKit
import MenubarFeature
import NotifyFeature
import RofiFeature
import ShimsCore
import SwiftUI

@main
struct DarwinShimsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var router: ServiceRouter?

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        TextEncoding.ensureUTF8()
        // Neither in the Dock nor in the app switcher
        NSApp.setActivationPolicy(.accessory)

        if AppService.isSuperfluous { exit(0) }
        AppService.replaceRunningInstance()
        StateMigration.run()

        // A new shim that needs the resident app is added to this list
        let server = SocketServer()
        let router = ServiceRouter(server: server, services: [
            RofiService(server: server),
            MenubarService(server: server),
            NotifyService(server: server),
            AppService(server: server),
        ])
        router.start()
        self.router = router
    }

    func applicationWillTerminate(_ notification: Notification) {
        router?.stop()
    }
}
