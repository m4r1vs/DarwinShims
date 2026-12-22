import Foundation
import Darwin

public final class StatusBarManager {
    public static let shared = StatusBarManager()

    private var controllers: [String: StatusItemController] = [:]
    private var orderedIds: [String] = []
    private var dirWatchSource: DispatchSourceFileSystemObject?
    private var dirFd: Int32 = -1
    private var reloadWorkItem: DispatchWorkItem?

    private init() {}

    public var configFilePath: String {
        if let envPath = ProcessInfo.processInfo.environment["MENUBAR_COMPAT_CONFIG"], !envPath.isEmpty {
            return envPath
        }
        return NSHomeDirectory() + "/.config/menubar-compat/config.json"
    }

    public func start() {
        reloadConfig()
        setupConfigDirectoryWatcher()
    }

    public func stop() {
        dirWatchSource?.cancel()
        dirWatchSource = nil
        if dirFd >= 0 {
            close(dirFd)
            dirFd = -1
        }
        for controller in controllers.values {
            controller.stop()
        }
        controllers.removeAll()
        orderedIds.removeAll()
    }

    public func reloadConfig() {
        let path = configFilePath
        guard FileManager.default.fileExists(atPath: path),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let rawJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // No config file or invalid JSON: remove existing items
            for controller in controllers.values {
                controller.stop()
            }
            controllers.removeAll()
            orderedIds.removeAll()
            return
        }

        var moduleIds: [String] = []
        if let explicitModules = rawJson["modules"] as? [String] {
            moduleIds = explicitModules
        } else if let modulesRight = rawJson["modules-right"] as? [String] {
            moduleIds = modulesRight
        } else {
            moduleIds = rawJson.keys.filter { $0 != "modules" && $0 != "modules-right" }.sorted()
        }

        var newConfigs: [ModuleConfig] = []
        for id in moduleIds {
            if let moduleDict = rawJson[id] as? [String: Any] {
                newConfigs.append(ModuleConfig(id: id, dict: moduleDict))
            }
        }

        let newIdSet = Set(newConfigs.map { $0.id })

        // Remove controllers that are no longer present
        for (existingId, controller) in controllers where !newIdSet.contains(existingId) {
            controller.stop()
            controllers.removeValue(forKey: existingId)
        }

        // Update or create controllers
        for cfg in newConfigs {
            if let existing = controllers[cfg.id] {
                existing.updateConfig(cfg)
            } else {
                controllers[cfg.id] = StatusItemController(config: cfg)
            }
        }

        orderedIds = newConfigs.map { $0.id }
    }

    public func handleSignal(_ sig: Int) -> Int {
        var count = 0
        for id in orderedIds {
            if let controller = controllers[id], controller.config.signal == sig {
                controller.refresh()
                count += 1
            }
        }
        return count
    }

    public func refresh(moduleId: String?) -> Int {
        if let target = moduleId, !target.isEmpty {
            if let controller = controllers[target] {
                controller.refresh()
                return 1
            }
            return 0
        } else {
            for controller in controllers.values {
                controller.refresh()
            }
            return controllers.count
        }
    }

    public func getStatus() -> [String: Any] {
        let items = orderedIds.compactMap { controllers[$0]?.statusDictionary() }
        return [
            "status": "ok",
            "config_path": configFilePath,
            "items": items
        ]
    }

    private func setupConfigDirectoryWatcher() {
        let configUrl = URL(fileURLWithPath: configFilePath)
        let dirPath = configUrl.deletingLastPathComponent().path

        try? FileManager.default.createDirectory(atPath: dirPath, withIntermediateDirectories: true)

        let fd = open(dirPath, O_EVTONLY)
        guard fd >= 0 else { return }
        self.dirFd = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .attrib],
            queue: .main
        )

        source.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.reloadWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.reloadConfig()
            }
            self.reloadWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }

        source.setCancelHandler {
            close(fd)
        }

        source.resume()
        self.dirWatchSource = source
    }
}
