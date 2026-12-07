import Foundation

// The installer manages the same file.
struct LoginItem {
    static let label = "dev.felipeascari.usdbrl.paymentsmanager"

    let directory: URL
    let appPath: String

    var plistURL: URL {
        directory.appendingPathComponent("\(Self.label).plist")
    }

    var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func standard(appPath: String) -> LoginItem {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return LoginItem(directory: home.appendingPathComponent("Library/LaunchAgents"), appPath: appPath)
    }

    func enable() throws {
        let plist: [String: Any] = [
            "Label": Self.label,
            "ProgramArguments": ["/usr/bin/open", "-a", appPath, "--args", "--background"],
            "RunAtLoad": true,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: plistURL, options: .atomic)
    }

    func disable() throws {
        guard isEnabled else { return }
        try FileManager.default.removeItem(at: plistURL)
    }
}
