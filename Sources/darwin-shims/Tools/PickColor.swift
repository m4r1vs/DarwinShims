import AppKit

/// Shows the system loupe; a click copies the color as #rrggbb, Escape cancels.
enum PickColor {
    static func run() -> Never {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.activate(ignoringOtherApps: true)
            NSColorSampler().show { picked in
                guard let hex = picked.flatMap(hex) else { exit(1) }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(hex, forType: .string)
                print(hex)
                exit(0)
            }
            app.run()
        }
        exit(1)
    }

    static func hex(_ color: NSColor) -> String? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        return String(format: "#%02x%02x%02x", parts[0], parts[1], parts[2])
    }
}
