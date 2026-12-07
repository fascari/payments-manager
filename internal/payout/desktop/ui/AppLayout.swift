import Foundation

extension Notification.Name {
    static let paymentsmanagerMenuRefresh = Notification.Name("usdbrl.paymentsmanager.menu-refresh")
}

// USDBRL_CONFIG_DIR and USDBRL_CACHE_DIR override the directories, as they do for the engine.
struct AppLayout {
    let bundle: URL
    let environment: [String: String]
    let home: URL

    static var current: AppLayout {
        AppLayout(
            bundle: Bundle.main.bundleURL,
            environment: ProcessInfo.processInfo.environment,
            home: FileManager.default.homeDirectoryForCurrentUser
        )
    }

    var configDirectory: URL {
        if let path = environment["USDBRL_CONFIG_DIR"], !path.isEmpty { return URL(fileURLWithPath: path) }
        return home.appendingPathComponent("Library/Application Support/PaymentsManager")
    }

    var cacheDirectory: URL {
        if let path = environment["USDBRL_CACHE_DIR"], !path.isEmpty { return URL(fileURLWithPath: path) }
        return home.appendingPathComponent("Library/Caches/PaymentsManager")
    }

    var engine: String {
        bundle.appendingPathComponent("Contents/Helpers/paymentsmanager").path
    }

    var displayVersion: String? {
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plist) as? [String: Any],
              let version = info["CFBundleShortVersionString"] as? String,
              let build = info["CFBundleVersion"] as? String else { return nil }
        return "\(version) (build \(build))"
    }

    var engineEnvironment: [String: String] {
        var environment = ["USDBRL_CONFIG_DIR": configDirectory.path, "USDBRL_CACHE_DIR": cacheDirectory.path]
        if let displayVersion {
            environment["USDBRL_DISPLAY_VERSION"] = displayVersion
        }
        return environment
    }

    var leftoverInstaller: URL {
        configDirectory.appendingPathComponent(".update")
    }
}
