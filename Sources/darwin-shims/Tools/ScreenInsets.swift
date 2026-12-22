import AppKit

/// Prints how much of each screen the menu bar and a visible Dock cover. yabai
/// pads windows from that area but does not report it. `x` and `w` match the
/// frame of a yabai display.
enum ScreenInsets {
    struct Insets: Codable, Equatable {
        let x, w, top, bottom, left, right: Int

        init(frame: NSRect, visible: NSRect) {
            x = Int(frame.minX.rounded())
            w = Int(frame.width.rounded())
            top = Int((frame.maxY - visible.maxY).rounded(.up))
            bottom = Int((visible.minY - frame.minY).rounded(.up))
            left = Int((visible.minX - frame.minX).rounded(.up))
            right = Int((frame.maxX - visible.maxX).rounded(.up))
        }
    }

    static func run() -> Never {
        let insets = MainActor.assumeIsolated {
            NSScreen.screens.map { Insets(frame: $0.frame, visible: $0.visibleFrame) }
        }
        guard let json = try? JSONEncoder().encode(insets) else { exit(1) }
        print(String(decoding: json, as: UTF8.self))
        exit(0)
    }
}
