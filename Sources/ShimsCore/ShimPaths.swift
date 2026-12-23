import Foundation

/// Every path the app and the CLI share. An environment variable overrides
/// each one, so a second daemon can run beside the installed one.
public enum ShimPaths {
    /// The project, and the directory of its state.
    static let projectName = "DarwinShims"
    /// What macOS calls the app: the bundle's file name and the names in Info.plist.
    public static let appName = "Nix"

    public static var socket: String {
        override("DARWIN_SHIMS_SOCKET") ?? "/tmp/darwin-shims-\(getuid()).sock"
    }

    /// Launcher entries of the picker. Clipboard recording needs this file too.
    public static var launcherConfig: String {
        override("DARWIN_SHIMS_LAUNCHER_CONFIG") ?? configDirectory + "/launcher.json"
    }

    /// Menu bar items, in Waybar's module format.
    public static var menubarConfig: String {
        override("DARWIN_SHIMS_MENUBAR_CONFIG") ?? configDirectory + "/menubar.json"
    }

    /// Clipboard history and pins.
    public static var stateDirectory: URL {
        if let path = override("DARWIN_SHIMS_STATE_DIR") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return applicationSupport.appendingPathComponent(projectName, isDirectory: true)
    }

    static var configDirectory: String {
        NSHomeDirectory() + "/.config/darwin-shims"
    }

    static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support", isDirectory: true)
    }

    private static func override(_ name: String) -> String? {
        guard let value = ProcessInfo.processInfo.environment[name], !value.isEmpty else { return nil }
        return value
    }
}
