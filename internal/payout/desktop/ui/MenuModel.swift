import Foundation

// Mirrors internal/menu Model and internal/cli appResponse. Go writes testdata/model-*.json and the Swift tests decode them.

struct MenuItem: Decodable {
    var text: String?
    var separator: Bool?
    var style: String?
    var trend: String?
    var size: Int?
    var symbol: String?
    var icon: Data?
    var href: String?
    var action: String?
    var args: [String]?
    var checked: Bool?
    var children: [MenuItem]?
    var highlight: String?
    var highlight_style: String?
}

struct MenuModel: Decodable {
    var title: MenuItem
    var items: [MenuItem]
    var texts: [String: String]
}

struct AppUpdate: Decodable {
    var status: String
    var tag: String?
    var dev: Bool?
}

struct AppResponse: Decodable {
    var version: Int
    var error: String?
    var model: MenuModel?
    var display_version: String?
    var interval: String?
    var alert_default: String?
    var update: AppUpdate?
    var installer: String?
    var installer_sha256: String?
}

struct AppRequest: Encodable {
    let version = 1
    var action: String
    var command: String?
    var args: [String]?
    var value: String?
}

enum MenuAction {
    static let refreshNow = "--refresh-now"
    static let openPaymentsManager = "--open-paymentsmanager"
    static let about = "--about"
    static let addAlert = "--add-alert"
    static let launchAtLogin = "--launch-at-login"
    static let quit = "--quit"
}

// Go formats its dialog texts with %s. Only the first placeholder is filled.
func fill(_ template: String, _ value: String) -> String {
    guard let range = template.range(of: "%s") else { return template }
    return template.replacingCharacters(in: range, with: value)
}
