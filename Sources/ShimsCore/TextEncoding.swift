import Foundation

/// The character encoding of the programs we start.
public enum TextEncoding {
    /// launchd sets no locale, and without one tools such as `pbcopy` do not read
    /// their input as UTF-8. Returns the `LC_CTYPE` to add, or nil if the
    /// environment already chooses a locale.
    public static func missingLocale(in environment: [String: String]) -> String? {
        let isChosen = ["LC_ALL", "LC_CTYPE", "LANG"].contains { environment[$0]?.isEmpty == false }
        return isChosen ? nil : "en_US.UTF-8"
    }

    /// Fills the gap for this process, and so for every program it starts.
    public static func ensureUTF8() {
        guard let locale = missingLocale(in: ProcessInfo.processInfo.environment) else { return }
        setenv("LC_CTYPE", locale, 1)
    }
}
