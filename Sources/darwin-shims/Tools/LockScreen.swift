import Darwin

/// Locks the session at once, like ⌃⌘Q, whatever the "require password after
/// sleep" delay is. `pmset displaysleepnow` only blanks the display, and
/// sending ⌃⌘Q would need Accessibility for the caller.
///
/// SACLockScreenImmediate() is what ⌃⌘Q itself uses. Its private framework only
/// exists in the dyld shared cache and has no SDK stub, hence dlopen.
enum LockScreen {
    static func run(checkOnly: Bool) -> Never {
        let framework = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
        guard let login = dlopen(framework, RTLD_LAZY),
              let symbol = dlsym(login, "SACLockScreenImmediate") else {
            fail("lock-screen: \(dlerror().map { String(cString: $0) } ?? "SACLockScreenImmediate not found")")
        }
        if checkOnly { exit(0) }
        let lock = unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)
        exit(lock() == 0 ? 0 : 1)
    }
}
