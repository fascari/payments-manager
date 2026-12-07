import AppKit

final class MenuClick {
    let item: MenuItem

    init(_ item: MenuItem) {
        self.item = item
    }
}

@MainActor
enum MenuBuilder {
    static func menu(from items: [MenuItem], target: AnyObject, action: Selector, loginEnabled: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in items {
            menu.addItem(entry(for: item, target: target, action: action, loginEnabled: loginEnabled))
        }
        return menu
    }

    private static func entry(for source: MenuItem, target: AnyObject, action: Selector, loginEnabled: Bool) -> NSMenuItem {
        if source.separator == true { return .separator() }
        let entry = NSMenuItem(title: source.text ?? "", action: nil, keyEquivalent: "")
        let children = source.children ?? []
        let clickable = source.action != nil || source.href != nil
        entry.isEnabled = clickable || !children.isEmpty
        entry.attributedTitle = label(source)
        if let name = source.symbol {
            entry.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        }
        if let icon = source.icon, let image = NSImage(data: icon) {
            image.size = NSSize(width: 16, height: 16)
            entry.image = image
            keepVisible(entry)
        }
        if !children.isEmpty {
            entry.submenu = menu(from: children, target: target, action: action, loginEnabled: loginEnabled)
        }
        if clickable {
            entry.target = target
            entry.action = action
            entry.representedObject = MenuClick(source)
        }
        let checked = source.checked == true || (source.action == MenuAction.launchAtLogin && loginEnabled)
        entry.state = checked ? .on : .off
        return entry
    }

    // macOS 27 hides menu images unless the app asks. The provider logo says whose
    // numbers these are, so it stays. Symbols follow the system and stay hidden.
    private static func keepVisible(_ entry: NSMenuItem) {
        if #available(macOS 27, *) {
            entry.preferredImageVisibility = .visible
        }
    }

    static func title(_ source: MenuItem) -> NSAttributedString {
        let font = NSFont.menuBarFont(ofSize: 0)
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if let color = color(source.style) {
            attributes[.foregroundColor] = color
        }
        let text = NSMutableAttributedString(string: source.text ?? "", attributes: attributes)
        if let trend = source.trend, let color = color(trend) {
            let arrow = trend == "up" ? " ▲" : " ▼"
            text.append(NSAttributedString(string: arrow, attributes: [.font: font, .foregroundColor: color]))
        }
        return text
    }

    // An explicit color keeps the information lines readable. The system draws a
    // disabled entry gray, and a semantic color such as labelColor is dimmed with it.
    private static func label(_ source: MenuItem) -> NSAttributedString {
        let font = NSFont.menuFont(ofSize: source.size.map { CGFloat($0) } ?? 0)
        let color = color(source.style) ?? plainText
        let text = NSMutableAttributedString(string: source.text ?? "", attributes: [.font: font, .foregroundColor: color])
        guard let highlight = source.highlight else { return text }
        let range = (text.string as NSString).range(of: highlight)
        guard range.location != NSNotFound else { return text }
        let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        text.addAttributes([.font: bold, .foregroundColor: self.color(source.highlight_style) ?? plainText], range: range)
        return text
    }

    private static let plainText = dynamic(light: 0x24292f, dark: 0xf0f3f6)

    static func color(_ style: String?) -> NSColor? {
        switch style {
        case "up": return dynamic(light: 0x1a7f37, dark: 0x3fb950)
        case "down": return dynamic(light: 0xcf222e, dark: 0xff7b72)
        case "warn": return dynamic(light: 0xbc4c00, dark: 0xffa657)
        case "rate": return dynamic(light: 0x24292f, dark: 0xf0f3f6)
        default: return nil
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255,
                alpha: 1
            )
        }
    }
}
