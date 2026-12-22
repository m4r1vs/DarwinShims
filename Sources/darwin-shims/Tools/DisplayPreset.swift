import Foundation

/// Switches the reference mode of the built-in display through the private
/// MonitorPanel framework, which System Settings uses. There is no public API.
enum DisplayPreset {
    /// Activates `second`, or `first` if `second` is active, and prints the new preset's name.
    static func toggle(_ first: String, _ second: String) -> Never {
        do {
            print(try switchPreset(first, second))
            exit(0)
        } catch let error as Failure {
            fail(error.message)
        } catch {
            fail("\(error)")
        }
    }

    private struct Failure: Error {
        let message: String
    }

    private static func switchPreset(_ first: String, _ second: String) throws -> String {
        guard let framework = Bundle(path: "/System/Library/PrivateFrameworks/MonitorPanel.framework"),
              framework.load(),
              let managerClass = NSClassFromString("MPDisplayMgr") as? NSObject.Type else {
            throw Failure(message: "Could not load MonitorPanel.framework")
        }
        let manager = managerClass.init()
        let displays = get(manager, "displays") as? [NSObject] ?? []
        guard let display = displays.first(where: {
            get($0, "isBuiltIn") as? Bool == true && get($0, "hasPresets") as? Bool == true
        }) else {
            throw Failure(message: "Built-in XDR display not available")
        }

        let active = (get(display, "activePreset") as? NSObject).flatMap { get($0, "presetName") as? String }
        let target = active == second ? first : second
        let presets = get(display, "presets") as? [NSObject] ?? []
        guard let preset = presets.first(where: {
            get($0, "isValid") as? Bool == true && get($0, "presetName") as? String == target
        }) else {
            throw Failure(message: "Preset not found: \(target)")
        }
        guard activate(preset, on: display) else {
            throw Failure(message: "Failed to switch preset to: \(target)")
        }
        return target
    }

    /// Reads a property; nil instead of an Objective-C exception if a macOS update removed it.
    private static func get(_ object: NSObject, _ property: String) -> Any? {
        guard object.responds(to: Selector(property)) else { return nil }
        return object.value(forKey: property)
    }

    private static func activate(_ preset: NSObject, on display: NSObject) -> Bool {
        let selector = Selector(("setActivePreset:"))
        guard display.responds(to: selector), let implementation = display.method(for: selector) else { return false }
        // perform(_:with:) cannot return a BOOL, so call the method directly
        typealias SetActivePreset = @convention(c) (NSObject, Selector, NSObject) -> Bool
        return unsafeBitCast(implementation, to: SetActivePreset.self)(display, selector, preset)
    }
}
